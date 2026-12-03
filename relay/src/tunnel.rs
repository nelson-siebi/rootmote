use axum::extract::ws::{Message, WebSocket};
use futures_util::{SinkExt, StreamExt};
use std::collections::HashMap;
use std::sync::Arc;
use tokio::sync::{mpsc, RwLock};
use tracing::info;

/// Bounded per-link queue keeps VPS RAM strictly constant even on slow 4G links.
const CHANNEL_CAPACITY: usize = 64;

pub struct OnlineHost {
    pub user_id: String,
    pub to_pc_tx: mpsc::Sender<Vec<u8>>,
    pub client_tx: Arc<RwLock<Option<mpsc::Sender<Vec<u8>>>>>,
}

#[derive(Clone, Default)]
pub struct TunnelRegistry {
    hosts: Arc<RwLock<HashMap<String, Arc<OnlineHost>>>>,
}

impl TunnelRegistry {
    pub async fn is_online(&self, device_id: &str) -> bool {
        self.hosts.read().await.contains_key(device_id)
    }

    pub async fn register_pc(
        &self,
        device_id: String,
        user_id: String,
        socket: WebSocket,
    ) {
        let (to_pc_tx, mut to_pc_rx) = mpsc::channel::<Vec<u8>>(CHANNEL_CAPACITY);
        let client_tx: Arc<RwLock<Option<mpsc::Sender<Vec<u8>>>>> = Arc::new(RwLock::new(None));

        let host = Arc::new(OnlineHost {
            user_id,
            to_pc_tx,
            client_tx: client_tx.clone(),
        });

        self.hosts.write().await.insert(device_id.clone(), host);
        info!("[Tunnel] PC '{device_id}' online");

        let (mut ws_tx, mut ws_rx) = socket.split();

        let send_task = tokio::spawn(async move {
            while let Some(bytes) = to_pc_rx.recv().await {
                if ws_tx.send(Message::Binary(bytes)).await.is_err() {
                    break;
                }
            }
        });

        while let Some(Ok(msg)) = ws_rx.next().await {
            match msg {
                Message::Binary(data) => {
                    if let Some(ref tx) = *client_tx.read().await {
                        let _ = tx.try_send(data);
                    }
                }
                Message::Close(_) => break,
                _ => {}
            }
        }

        send_task.abort();
        self.hosts.write().await.remove(&device_id);
        info!("[Tunnel] PC '{device_id}' offline");
    }

    pub async fn attach_client(
        &self,
        device_id: String,
        user_id: String,
        socket: WebSocket,
    ) {
        let host = {
            let map = self.hosts.read().await;
            map.get(&device_id).cloned()
        };

        let Some(host) = host else {
            return;
        };
        if host.user_id != user_id {
            return;
        }

        let (to_client_tx, mut to_client_rx) = mpsc::channel::<Vec<u8>>(CHANNEL_CAPACITY);
        *host.client_tx.write().await = Some(to_client_tx);
        info!("[Tunnel] Mobile client attached to PC '{device_id}'");

        let (mut ws_tx, mut ws_rx) = socket.split();

        let send_task = tokio::spawn(async move {
            while let Some(bytes) = to_client_rx.recv().await {
                if ws_tx.send(Message::Binary(bytes)).await.is_err() {
                    break;
                }
            }
        });

        while let Some(Ok(msg)) = ws_rx.next().await {
            match msg {
                Message::Binary(data) => {
                    let _ = host.to_pc_tx.try_send(data);
                }
                Message::Close(_) => break,
                _ => {}
            }
        }

        send_task.abort();
        *host.client_tx.write().await = None;
        info!("[Tunnel] Mobile client detached from PC '{device_id}'");
    }
}
