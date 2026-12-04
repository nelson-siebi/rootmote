use axum::extract::ws::{Message, WebSocket};
use futures_util::{SinkExt, StreamExt};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use tokio::sync::{mpsc, RwLock};
use tracing::info;

/// Priority queue sizing (tuned for 2 GB RAM VPS hosting multiple projects).
const CHANNEL_CAPACITY_FREE: usize = 32;
const CHANNEL_CAPACITY_PRO: usize = 96;

pub struct OnlineHost {
    pub user_id: String,
    pub is_pro: bool,
    pub to_pc_tx: mpsc::Sender<Vec<u8>>,
    pub client_tx: Arc<RwLock<Option<mpsc::Sender<Vec<u8>>>>>,
}

#[derive(Clone, Default)]
pub struct TunnelRegistry {
    hosts: Arc<RwLock<HashMap<String, Arc<OnlineHost>>>>,
    bytes_relayed: Arc<AtomicU64>,
    total_sessions: Arc<AtomicU64>,
}

impl TunnelRegistry {
    pub async fn is_online(&self, device_id: &str) -> bool {
        self.hosts.read().await.contains_key(device_id)
    }

    pub async fn online_count(&self) -> usize {
        self.hosts.read().await.len()
    }

    pub fn bytes_relayed(&self) -> u64 {
        self.bytes_relayed.load(Ordering::Relaxed)
    }

    pub fn total_sessions(&self) -> u64 {
        self.total_sessions.load(Ordering::Relaxed)
    }

    pub async fn register_pc(
        &self,
        device_id: String,
        user_id: String,
        is_pro: bool,
        socket: WebSocket,
    ) {
        let cap = if is_pro {
            CHANNEL_CAPACITY_PRO
        } else {
            CHANNEL_CAPACITY_FREE
        };
        let (to_pc_tx, mut to_pc_rx) = mpsc::channel::<Vec<u8>>(cap);
        let client_tx: Arc<RwLock<Option<mpsc::Sender<Vec<u8>>>>> = Arc::new(RwLock::new(None));

        let host = Arc::new(OnlineHost {
            user_id,
            is_pro,
            to_pc_tx,
            client_tx: client_tx.clone(),
        });

        self.hosts.write().await.insert(device_id.clone(), host);
        self.total_sessions.fetch_add(1, Ordering::Relaxed);
        info!(
            "[Tunnel] PC '{device_id}' online (tier={})",
            if is_pro { "PRO-PRIORITY" } else { "FREE" }
        );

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
                    self.bytes_relayed.fetch_add(data.len() as u64, Ordering::Relaxed);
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

        let cap = if host.is_pro {
            CHANNEL_CAPACITY_PRO
        } else {
            CHANNEL_CAPACITY_FREE
        };
        let (to_client_tx, mut to_client_rx) = mpsc::channel::<Vec<u8>>(cap);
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
