use axum::extract::ws::{Message, WebSocket};
use futures_util::{SinkExt, StreamExt};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Arc;
use tokio::sync::{mpsc, RwLock};
use tracing::info;

/// Priority queue sizing (tuned for 2 GB RAM VPS hosting multiple projects).
const CHANNEL_CAPACITY_FREE: usize = 64;
const CHANNEL_CAPACITY_PRO: usize = 192;
const PRIORITY_FRAME_MAX_BYTES: usize = 512;

pub struct OnlineHost {
    pub user_id: String,
    pub pc_name: String,
    pub owner_email: Option<String>,
    pub share_code: String,
    pub access_pin: RwLock<Option<String>>,
    pub allow_guest: AtomicBool,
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

    #[allow(clippy::too_many_arguments)]
    pub async fn register_pc(
        &self,
        device_id: String,
        user_id: String,
        pc_name: String,
        owner_email: Option<String>,
        access_pin: Option<String>,
        allow_guest: bool,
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
        let share_code = device_id
            .chars()
            .filter(|c| c.is_ascii_alphanumeric())
            .take(8)
            .collect::<String>()
            .to_uppercase();

        let host = Arc::new(OnlineHost {
            user_id,
            pc_name,
            owner_email,
            share_code,
            access_pin: RwLock::new(access_pin),
            allow_guest: AtomicBool::new(allow_guest),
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
            let mut hb = tokio::time::interval(std::time::Duration::from_secs(20));
            hb.tick().await;
            loop {
                tokio::select! {
                    msg = to_pc_rx.recv() => {
                        let Some(bytes) = msg else { break; };
                        if ws_tx.send(Message::Binary(bytes)).await.is_err() {
                            break;
                        }
                    }
                    _ = hb.tick() => {
                        if ws_tx.send(Message::Ping(vec![])).await.is_err() {
                            break;
                        }
                    }
                }
            }
        });

        loop {
            let incoming = match tokio::time::timeout(
                std::time::Duration::from_secs(65),
                ws_rx.next(),
            )
            .await
            {
                Ok(Some(Ok(msg))) => msg,
                _ => break,
            };
            match incoming {
                Message::Binary(data) => {
                    self.bytes_relayed.fetch_add(data.len() as u64, Ordering::Relaxed);
                    if let Some(ref tx) = *client_tx.read().await {
                        if data.len() <= PRIORITY_FRAME_MAX_BYTES {
                            let _ = tokio::time::timeout(
                                std::time::Duration::from_millis(100),
                                tx.send(data),
                            )
                            .await;
                        } else {
                            let _ = tx.try_send(data);
                        }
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

    pub async fn update_host_access(
        &self,
        device_id: &str,
        user_id: &str,
        access_pin: Option<String>,
        allow_guest: bool,
    ) -> bool {
        let host = self.hosts.read().await.get(device_id).cloned();
        let Some(host) = host else {
            return false;
        };
        if host.user_id != user_id {
            return false;
        }
        *host.access_pin.write().await = access_pin;
        host.allow_guest.store(allow_guest, Ordering::Relaxed);
        true
    }

    pub async fn find_guest_host(
        &self,
        target: &str,
        pin: &str,
    ) -> Result<(String, Arc<OnlineHost>), &'static str> {
        let target_clean = target.trim();
        let pin_clean = pin.trim();
        let snapshot: Vec<(String, Arc<OnlineHost>)> = self
            .hosts
            .read()
            .await
            .iter()
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect();

        let matched: Option<(String, Arc<OnlineHost>)> = if !target_clean.is_empty() {
            snapshot.into_iter().find(|(dev_id, h)| {
                dev_id.eq_ignore_ascii_case(target_clean)
                    || h.share_code.eq_ignore_ascii_case(target_clean)
                    || h.pc_name.eq_ignore_ascii_case(target_clean)
                    || h.owner_email
                        .as_deref()
                        .map(|e| e.eq_ignore_ascii_case(target_clean))
                        .unwrap_or(false)
            })
        } else {
            let mut candidates = Vec::new();
            for (dev_id, h) in snapshot {
                if !h.allow_guest.load(Ordering::Relaxed) {
                    continue;
                }
                let expected = h.access_pin.read().await.clone();
                let matches = match expected {
                    None => pin_clean.is_empty(),
                    Some(ref code) => !pin_clean.is_empty() && pin_clean == code,
                };
                if matches {
                    candidates.push((dev_id, h));
                }
            }
            if candidates.len() > 1 {
                return Err("Plusieurs PC utilisent ce code : précisez l'ID du PC ou l'email du propriétaire.");
            }
            candidates.into_iter().next()
        };

        let Some((dev_id, host)) = matched else {
            return Err("Aucun PC en ligne trouvé avec ces informations.");
        };
        if !host.allow_guest.load(Ordering::Relaxed) {
            return Err("Ce PC n'autorise pas la connexion d'autres utilisateurs.");
        }
        let expected_pin = host.access_pin.read().await.clone();
        if let Some(expected) = expected_pin {
            if pin_clean != expected {
                return Err("Code à 4 chiffres incorrect.");
            }
        }
        Ok((dev_id, host))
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
        Self::bridge_client_socket(host, &device_id, socket, "Mobile").await;
    }

    pub async fn attach_guest_client(
        &self,
        device_id: String,
        host: Arc<OnlineHost>,
        socket: WebSocket,
    ) {
        Self::bridge_client_socket(host, &device_id, socket, "Guest").await;
    }

    async fn bridge_client_socket(
        host: Arc<OnlineHost>,
        device_id: &str,
        socket: WebSocket,
        label: &str,
    ) {
        let cap = if host.is_pro {
            CHANNEL_CAPACITY_PRO
        } else {
            CHANNEL_CAPACITY_FREE
        };
        let (to_client_tx, mut to_client_rx) = mpsc::channel::<Vec<u8>>(cap);
        *host.client_tx.write().await = Some(to_client_tx);
        info!("[Tunnel] {label} client attached to PC '{device_id}'");

        let (mut ws_tx, mut ws_rx) = socket.split();

        let send_task = tokio::spawn(async move {
            let mut hb = tokio::time::interval(std::time::Duration::from_secs(20));
            hb.tick().await;
            loop {
                tokio::select! {
                    msg = to_client_rx.recv() => {
                        let Some(bytes) = msg else { break; };
                        if ws_tx.send(Message::Binary(bytes)).await.is_err() {
                            break;
                        }
                    }
                    _ = hb.tick() => {
                        if ws_tx.send(Message::Ping(vec![])).await.is_err() {
                            break;
                        }
                    }
                }
            }
        });

        loop {
            let incoming = match tokio::time::timeout(
                std::time::Duration::from_secs(65),
                ws_rx.next(),
            )
            .await
            {
                Ok(Some(Ok(msg))) => msg,
                _ => break,
            };
            match incoming {
                Message::Binary(data) => {
                    let _ = host.to_pc_tx.try_send(data);
                }
                Message::Close(_) => break,
                _ => {}
            }
        }

        send_task.abort();
        *host.client_tx.write().await = None;
        info!("[Tunnel] {label} client detached from PC '{device_id}'");
    }
}
