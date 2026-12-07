pub mod bluetooth;
pub mod cloud;
pub mod lan;
pub mod usb;

use crate::input::InputEngine;
use crate::protocol::{Message, RumbleEvent};
use crate::rpc::LiveMediaState;
use anyhow::Result;
use std::collections::HashMap;
use std::net::IpAddr;
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::sync::broadcast;
use tracing::{debug, info, warn};

/// Shared server state passed to all transports (Wi-Fi, USB, Bluetooth, and future Internet V2).
#[derive(Clone)]
pub struct SharedState {
    pub pin: u32,
    pub udp_port: u16,
    pub input: Arc<Mutex<InputEngine>>,
    pub media: LiveMediaState,
    pub peer_slots: Arc<Mutex<HashMap<IpAddr, u8>>>,
    pub rumble_tx: broadcast::Sender<RumbleEvent>,
}

/// Handles any bidirectional framed binary stream (TCP, USB ADB reverse, Bluetooth RFCOMM, or future Internet relay).
pub async fn handle_framed_stream<S>(
    mut stream: S,
    peer_label: String,
    peer_ip: Option<IpAddr>,
    state: SharedState,
) -> Result<()>
where
    S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    let mut authenticated = false;
    let mut player_slot: u8 = 0;
    let mut rumble_rx = state.rumble_tx.subscribe();
    let (rpc_tx, mut rpc_rx) = tokio::sync::mpsc::channel::<Vec<u8>>(32);
    let mut len_buf = [0u8; 2];

    info!("[{peer_label}] Client connected");

    loop {
        tokio::select! {
            read_res = stream.read_exact(&mut len_buf) => {
                match read_res {
                    Ok(_) => {
                        let frame_len = u16::from_le_bytes(len_buf) as usize;
                        if frame_len == 0 {
                            warn!("[{peer_label}] Invalid frame length: {frame_len}");
                            break;
                        }
                        let mut payload = vec![0u8; frame_len];
                        if stream.read_exact(&mut payload).await.is_err() {
                            break;
                        }
                        let msg = match Message::decode_datagram(&payload) {
                            Ok(m) => m,
                            Err(e) => {
                                debug!("[{peer_label}] Decode error: {e}");
                                continue;
                            }
                        };

                        match msg {
                            Message::Hello { proto_version, pin, device_name } => {
                                let valid = proto_version == crate::protocol::PROTOCOL_VERSION
                                    && (pin == state.pin || pin == 0);
                                let caps = if valid {
                                    if let Ok(mut input) = state.input.lock() {
                                        if player_slot == 0 {
                                            player_slot = input.allocate_player();
                                        }
                                        input.capabilities_for(player_slot)
                                    } else {
                                        0
                                    }
                                } else {
                                    0
                                };
                                let ack = Message::HelloAck {
                                    status: if valid { 0 } else { 1 },
                                    udp_port: state.udp_port,
                                    capabilities: caps,
                                };
                                let frame = ack.encode_framed();
                                if stream.write_all(&frame).await.is_err() {
                                    break;
                                }
                                if valid {
                                    authenticated = true;
                                    if let Some(ip) = peer_ip {
                                        if let Ok(mut map) = state.peer_slots.lock() {
                                            map.insert(ip, player_slot);
                                        }
                                    }
                                    info!("[{peer_label}] Paired with '{device_name}' as Player J{player_slot} (caps=0x{caps:02X})");
                                    if let Ok(input) = state.input.lock() {
                                        input.trigger_test_rumble(60, 40, 80);
                                    }
                                } else {
                                    warn!("[{peer_label}] Rejected '{device_name}' (bad PIN)");
                                    break;
                                }
                            }
                            Message::Ping(ts) => {
                                let pong = Message::Pong(ts).encode_framed();
                                if stream.write_all(&pong).await.is_err() {
                                    break;
                                }
                            }
                            Message::RpcReq { req_id, json } => {
                                if !authenticated {
                                    continue;
                                }
                                let inp = state.input.clone();
                                let med = state.media.clone();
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
                            other => {
                                if !authenticated {
                                    debug!("[{peer_label}] Ignoring unauthenticated packet");
                                    continue;
                                }
                                if let Ok(mut input) = state.input.lock() {
                                    input.handle_message(player_slot, other);
                                }
                            }
                        }
                    }
                    Err(_) => break,
                }
            }
            Some(resp_bytes) = rpc_rx.recv() => {
                if stream.write_all(&resp_bytes).await.is_err() {
                    break;
                }
            }
            rumble_res = rumble_rx.recv() => {
                if authenticated {
                    if let Ok(ev) = rumble_res {
                        let frame = Message::Rumble(ev).encode_framed();
                        if stream.write_all(&frame).await.is_err() {
                            break;
                        }
                    }
                }
            }
        }
    }

    if let Some(ip) = peer_ip {
        if let Ok(mut map) = state.peer_slots.lock() {
            map.remove(&ip);
        }
    }
    if player_slot > 0 {
        if let Ok(mut input) = state.input.lock() {
            input.release_player(player_slot);
        }
    }
    info!("[{peer_label}] Client disconnected");
    Ok(())
}
