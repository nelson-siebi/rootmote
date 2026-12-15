use crate::protocol::Message;
use crate::transport::SharedState;
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::oneshot;
use tokio_tungstenite::{connect_async, tungstenite::Message as WsMsg};
use tracing::{debug, info, warn};

pub const DEFAULT_CLOUD_URL: &str = "https://rootmote.izyboost.site";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CloudProfile {
    pub cloud_url: String,
    pub cloud_token: String,
    #[serde(default)]
    pub email: Option<String>,
    #[serde(default = "default_true")]
    pub auto_accept: bool,
    #[serde(default = "default_access_pin")]
    pub access_pin: String,
    #[serde(default = "default_true")]
    pub require_pin: bool,
    #[serde(default = "default_true")]
    pub allow_guest: bool,
}

fn default_true() -> bool {
    true
}

fn default_access_pin() -> String {
    "0000".to_string()
}

pub fn sanitize_pin(raw: &str) -> String {
    let digits: String = raw.chars().filter(|c| c.is_ascii_digit()).take(4).collect();
    if digits.len() == 4 {
        digits
    } else {
        "0000".to_string()
    }
}

fn profile_path() -> PathBuf {
    #[cfg(target_os = "windows")]
    let base = std::env::var_os("APPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    #[cfg(not(target_os = "windows"))]
    let base = std::env::var_os("HOME")
        .map(|h| PathBuf::from(h).join(".config"))
        .unwrap_or_else(|| PathBuf::from("."));
    base.join("RootMote").join("cloud.json")
}

pub fn load_cloud_profile() -> Option<CloudProfile> {
    let raw = std::fs::read_to_string(profile_path()).ok()?;
    let p: CloudProfile = serde_json::from_str(&raw).ok()?;
    if p.cloud_token.trim().is_empty() {
        return None;
    }
    Some(p)
}

pub fn save_cloud_profile(p: &CloudProfile) -> std::io::Result<()> {
    let path = profile_path();
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let json = serde_json::to_string_pretty(p).unwrap_or_default();
    std::fs::write(path, json)
}

pub fn clear_cloud_profile() {
    let _ = std::fs::remove_file(profile_path());
}

pub struct CloudManager {
    pub pc_name: String,
    pub device_id: String,
    pub state: SharedState,
    pub enabled: AtomicBool,
    pub connected: AtomicBool,
    pub auto_accept: AtomicBool,
    pub require_pin: AtomicBool,
    pub allow_guest: AtomicBool,
    pub access_pin: Mutex<String>,
    pub email: Mutex<Option<String>>,
    pub cloud_url: Mutex<String>,
    pub last_error: Mutex<Option<String>>,
    pending_prompt: Mutex<Option<(String, oneshot::Sender<bool>)>>,
    task_handle: Mutex<Option<tokio::task::JoinHandle<()>>>,
}

impl CloudManager {
    pub fn new(pc_name: String, device_id: String, state: SharedState) -> Arc<Self> {
        let saved = load_cloud_profile();
        let auto = saved.as_ref().map(|p| p.auto_accept).unwrap_or(true);
        let req_pin = saved.as_ref().map(|p| p.require_pin).unwrap_or(true);
        let allow_g = saved.as_ref().map(|p| p.allow_guest).unwrap_or(true);
        let pin = saved
            .as_ref()
            .map(|p| sanitize_pin(&p.access_pin))
            .unwrap_or_else(default_access_pin);
        let email = saved.as_ref().and_then(|p| p.email.clone());
        let url = saved
            .as_ref()
            .map(|p| p.cloud_url.clone())
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| DEFAULT_CLOUD_URL.to_string());

        Arc::new(Self {
            pc_name,
            device_id,
            state,
            enabled: AtomicBool::new(false),
            connected: AtomicBool::new(false),
            auto_accept: AtomicBool::new(auto),
            require_pin: AtomicBool::new(req_pin),
            allow_guest: AtomicBool::new(allow_g),
            access_pin: Mutex::new(pin),
            email: Mutex::new(email),
            cloud_url: Mutex::new(url),
            last_error: Mutex::new(None),
            pending_prompt: Mutex::new(None),
            task_handle: Mutex::new(None),
        })
    }

    pub fn share_code(&self) -> String {
        self.device_id
            .chars()
            .filter(|c| c.is_ascii_alphanumeric())
            .take(8)
            .collect::<String>()
            .to_uppercase()
    }

    pub fn start_saved_if_any(self: &Arc<Self>) {
        if let Some(p) = load_cloud_profile() {
            self.start_tunnel(p.cloud_url, p.cloud_token, p.email, p.auto_accept, false);
        }
    }

    pub fn start_tunnel(
        self: &Arc<Self>,
        cloud_url: String,
        token: String,
        email: Option<String>,
        auto_accept: bool,
        persist: bool,
    ) {
        let url = if cloud_url.trim().is_empty() {
            DEFAULT_CLOUD_URL.to_string()
        } else {
            cloud_url.trim().to_string()
        };
        if persist {
            let pin = self
                .access_pin
                .lock()
                .map(|g| g.clone())
                .unwrap_or_else(|_| default_access_pin());
            let _ = save_cloud_profile(&CloudProfile {
                cloud_url: url.clone(),
                cloud_token: token.clone(),
                email: email.clone(),
                auto_accept,
                access_pin: pin,
                require_pin: self.require_pin.load(Ordering::Relaxed),
                allow_guest: self.allow_guest.load(Ordering::Relaxed),
            });
        }
        self.auto_accept.store(auto_accept, Ordering::Relaxed);
        if let Ok(mut e) = self.email.lock() {
            *e = email;
        }
        if let Ok(mut u) = self.cloud_url.lock() {
            *u = url.clone();
        }
        self.enabled.store(true, Ordering::Relaxed);

        if let Ok(mut h) = self.task_handle.lock() {
            if let Some(prev) = h.take() {
                prev.abort();
            }
            let mgr = Arc::clone(self);
            *h = Some(tokio::spawn(async move {
                run_cloud_tunnel(url, token, mgr).await;
            }));
        }
    }

    pub fn stop_tunnel(&self) {
        self.enabled.store(false, Ordering::Relaxed);
        self.connected.store(false, Ordering::Relaxed);
        if let Ok(mut e) = self.email.lock() {
            *e = None;
        }
        if let Ok(mut h) = self.task_handle.lock() {
            if let Some(prev) = h.take() {
                prev.abort();
            }
        }
        clear_cloud_profile();
    }

    pub fn set_auto_accept(&self, auto: bool) {
        self.auto_accept.store(auto, Ordering::Relaxed);
        if let Some(mut p) = load_cloud_profile() {
            p.auto_accept = auto;
            let _ = save_cloud_profile(&p);
        }
    }

    pub fn set_guest_access(
        self: &Arc<Self>,
        raw_pin: &str,
        require_pin: bool,
        allow_guest: bool,
    ) {
        let pin = sanitize_pin(raw_pin);
        if let Ok(mut g) = self.access_pin.lock() {
            *g = pin.clone();
        }
        self.require_pin.store(require_pin, Ordering::Relaxed);
        self.allow_guest.store(allow_guest, Ordering::Relaxed);
        if let Some(mut p) = load_cloud_profile() {
            p.access_pin = pin;
            p.require_pin = require_pin;
            p.allow_guest = allow_guest;
            let _ = save_cloud_profile(&p);
        }
        if self.enabled.load(Ordering::Relaxed) {
            self.start_saved_if_any();
        }
    }

    pub fn pending_device(&self) -> Option<String> {
        self.pending_prompt
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|(name, _)| name.clone()))
    }

    pub fn resolve_pending(&self, allow: bool) -> bool {
        if let Ok(mut g) = self.pending_prompt.lock() {
            if let Some((_, tx)) = g.take() {
                let _ = tx.send(allow);
                return true;
            }
        }
        false
    }

    async fn ask_user_approval(&self, device_name: &str) -> bool {
        if self.auto_accept.load(Ordering::Relaxed) {
            return true;
        }
        let (tx, rx) = oneshot::channel::<bool>();
        if let Ok(mut g) = self.pending_prompt.lock() {
            *g = Some((device_name.to_string(), tx));
        }

        // Also trigger native OS popup so user sees it even if dashboard window is closed!
        let dev_clone = device_name.to_string();
        let popup_fut = tokio::task::spawn_blocking(move || show_native_approval_popup(&dev_clone));

        let allowed = tokio::select! {
            res = rx => res.unwrap_or(false),
            res = popup_fut => res.unwrap_or(false),
            _ = tokio::time::sleep(Duration::from_secs(45)) => false,
        };
        if let Ok(mut g) = self.pending_prompt.lock() {
            *g = None;
        }
        allowed
    }
}

#[cfg(target_os = "windows")]
fn show_native_approval_popup(device_name: &str) -> bool {
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        MessageBoxW, IDYES, MB_ICONQUESTION, MB_SYSTEMMODAL, MB_YESNO,
    };
    let title: Vec<u16> = "RootMote — Connexion Internet\0".encode_utf16().collect();
    let msg: Vec<u16> = format!(
        "L'appareil « {device_name} » souhaite se connecter à ce PC via Internet.\n\nAutoriser le contrôle à distance ?\0"
    )
    .encode_utf16()
    .collect();
    let res = unsafe {
        MessageBoxW(
            std::ptr::null_mut(),
            msg.as_ptr(),
            title.as_ptr(),
            MB_YESNO | MB_ICONQUESTION | MB_SYSTEMMODAL,
        )
    };
    res == IDYES
}

#[cfg(not(target_os = "windows"))]
fn show_native_approval_popup(_device_name: &str) -> bool {
    // On Linux, Web UI banner /api/cloud/approve handles interactive approval
    std::thread::sleep(Duration::from_secs(45));
    false
}

/// Maintains an auto-reconnecting binary WebSocket tunnel to the RootMote Cloud Relay.
pub async fn run_cloud_tunnel(cloud_url: String, token: String, mgr: Arc<CloudManager>) {
    let base = cloud_url.trim_end_matches('/');
    let ws_base = if let Some(rest) = base.strip_prefix("https://") {
        format!("wss://{rest}")
    } else if let Some(rest) = base.strip_prefix("http://") {
        format!("ws://{rest}")
    } else {
        base.to_string()
    };

    loop {
        let access_pin = mgr
            .access_pin
            .lock()
            .map(|g| g.clone())
            .unwrap_or_else(|_| default_access_pin());
        let require_pin = mgr.require_pin.load(Ordering::Relaxed);
        let allow_guest = mgr.allow_guest.load(Ordering::Relaxed);
        let email_q = mgr
            .email
            .lock()
            .ok()
            .and_then(|g| g.clone())
            .unwrap_or_default();
        let url = format!(
            "{ws_base}/ws/pc?token={}&device_id={}&name={}&os={}&access_pin={}&require_pin={}&allow_guest={}&email={}",
            token,
            mgr.device_id.replace(' ', "_"),
            mgr.pc_name.replace(' ', "_"),
            std::env::consts::OS,
            access_pin,
            require_pin,
            allow_guest,
            email_q
        );
        info!("[Cloud] Connecting to relay at {ws_base}...");
        match connect_async(&url).await {
            Ok((ws_stream, _)) => {
                mgr.connected.store(true, Ordering::Relaxed);
                if let Ok(mut e) = mgr.last_error.lock() {
                    *e = None;
                }
                info!("[Cloud] Connected — PC '{}' is now online for Internet remote access", mgr.pc_name);
                let (mut ws_tx, mut ws_rx) = ws_stream.split();
                let mut rumble_rx = mgr.state.rumble_tx.subscribe();
                let (rpc_tx, mut rpc_rx) = tokio::sync::mpsc::channel::<Vec<u8>>(32);
                let mut hb = tokio::time::interval(Duration::from_secs(20));
                hb.tick().await;
                let mut last_activity = tokio::time::Instant::now();
                let mut player_slot: u8 = 0;

                loop {
                    tokio::select! {
                        _ = hb.tick() => {
                            if last_activity.elapsed() > Duration::from_secs(50) {
                                warn!("[Cloud] Relay heartbeat timeout, reconnecting...");
                                break;
                            }
                            if ws_tx.send(WsMsg::Ping(vec![])).await.is_err() {
                                break;
                            }
                        }
                        incoming = ws_rx.next() => {
                            last_activity = tokio::time::Instant::now();
                            match incoming {
                                Some(Ok(WsMsg::Binary(data))) => {
                                    let payload: &[u8] = if data.len() >= 3 {
                                        let declared = u16::from_le_bytes([data[0], data[1]]) as usize;
                                        if declared == data.len() - 2 {
                                            &data[2..]
                                        } else {
                                            &data
                                        }
                                    } else {
                                        &data
                                    };

                                    match Message::decode_datagram(payload) {
                                        Ok(Message::Hello { device_name, .. }) => {
                                            let allowed = mgr.ask_user_approval(&device_name).await;
                                            if !allowed {
                                                let rej = Message::HelloAck {
                                                    status: 1,
                                                    udp_port: 0,
                                                    capabilities: 0,
                                                }
                                                .encode_framed();
                                                let _ = ws_tx.send(WsMsg::Binary(rej.to_vec())).await;
                                                warn!("[Cloud] Remote client '{device_name}' rejected by user");
                                                continue;
                                            }
                                            let caps = if let Ok(mut input) = mgr.state.input.lock() {
                                                if player_slot == 0 {
                                                    player_slot = input.allocate_player();
                                                }
                                                input.capabilities_for(player_slot)
                                            } else {
                                                0
                                            };
                                            let ack = Message::HelloAck {
                                                status: 0,
                                                udp_port: 0,
                                                capabilities: caps,
                                            }
                                            .encode_framed();
                                            let _ = ws_tx.send(WsMsg::Binary(ack.to_vec())).await;
                                            info!("[Cloud] Remote client '{device_name}' paired (slot {player_slot})");
                                        }
                                        Ok(Message::Ping(ts)) => {
                                            let pong = Message::Pong(ts).encode_framed();
                                            let _ = ws_tx.send(WsMsg::Binary(pong.to_vec())).await;
                                        }
                                        Ok(Message::RpcReq { req_id, json }) => {
                                            let inp = mgr.state.input.clone();
                                            let med = mgr.state.media.clone();
                                            let tx = rpc_tx.clone();
                                            tokio::spawn(async move {
                                                let res_json = tokio::task::spawn_blocking(move || {
                                                    crate::rpc::handle_rpc(&json, &inp, &med)
                                                })
                                                .await
                                                .unwrap_or_else(|_| r#"{"ok":false,"error":"RPC task failed"}"#.to_string());
                                                let resp = Message::RpcRes { req_id, json: res_json }.encode_framed();
                                                let _ = tx.send(resp.to_vec()).await;
                                            });
                                        }
                                        Ok(msg) => {
                                            if player_slot == 0 {
                                                if let Ok(mut input) = mgr.state.input.lock() {
                                                    player_slot = input.allocate_player();
                                                }
                                            }
                                            if let Ok(mut input) = mgr.state.input.lock() {
                                                input.handle_message(player_slot, msg);
                                            }
                                        }
                                        Err(e) => {
                                            debug!("[Cloud] Decode error: {e}");
                                        }
                                    }
                                }
                                Some(Ok(WsMsg::Ping(p))) => {
                                    let _ = ws_tx.send(WsMsg::Pong(p)).await;
                                }
                                Some(Ok(WsMsg::Pong(_))) => {}
                                Some(Ok(WsMsg::Close(_))) | None => break,
                                Some(Err(_)) => break,
                                _ => {}
                            }
                        }
                        Some(resp_bytes) = rpc_rx.recv() => {
                            if ws_tx.send(WsMsg::Binary(resp_bytes)).await.is_err() {
                                break;
                            }
                        }
                        Ok(ev) = rumble_rx.recv() => {
                            let rumble = Message::Rumble(ev).encode_framed();
                            if ws_tx.send(WsMsg::Binary(rumble.to_vec())).await.is_err() {
                                break;
                            }
                        }
                    }
                }
                mgr.connected.store(false, Ordering::Relaxed);
                if player_slot > 0 {
                    if let Ok(mut input) = mgr.state.input.lock() {
                        input.release_player(player_slot);
                    }
                }
                warn!("[Cloud] Disconnected from relay, retrying in 4s...");
            }
            Err(e) => {
                mgr.connected.store(false, Ordering::Relaxed);
                if let Ok(mut err) = mgr.last_error.lock() {
                    *err = Some(e.to_string());
                }
                warn!("[Cloud] Connection error ({e}), retrying in 6s...");
            }
        }
        tokio::time::sleep(Duration::from_secs(5)).await;
    }
}
