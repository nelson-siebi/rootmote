use crate::protocol::Message;
use crate::transport::SharedState;
use futures_util::{SinkExt, StreamExt};
use std::time::Duration;
use tokio_tungstenite::{connect_async, tungstenite::Message as WsMsg};
use tracing::{debug, info, warn};

/// Maintains an auto-reconnecting binary WebSocket tunnel to the RootMote Cloud Relay
/// so the user's phone can control this PC from anywhere over the Internet (4G/5G/Wi-Fi).
pub async fn run_cloud_tunnel(
    cloud_url: String,
    token: String,
    device_id: String,
    pc_name: String,
    state: SharedState,
) {
    let base = cloud_url.trim_end_matches('/');
    let ws_base = if let Some(rest) = base.strip_prefix("https://") {
        format!("wss://{rest}")
    } else if let Some(rest) = base.strip_prefix("http://") {
        format!("ws://{rest}")
    } else {
        base.to_string()
    };

    let url = format!(
        "{ws_base}/ws/pc?token={}&device_id={}&name={}&os={}",
        token,
        device_id.replace(' ', "_"),
        pc_name.replace(' ', "_"),
        std::env::consts::OS
    );

    loop {
        info!("[Cloud] Connecting to relay at {ws_base}...");
        match connect_async(&url).await {
            Ok((ws_stream, _)) => {
                info!("[Cloud] Connected — PC '{pc_name}' is now online for Internet remote access");
                let (mut ws_tx, mut ws_rx) = ws_stream.split();
                let mut rumble_rx = state.rumble_tx.subscribe();
                let mut player_slot: u8 = 0;

                loop {
                    tokio::select! {
                        incoming = ws_rx.next() => {
                            match incoming {
                                Some(Ok(WsMsg::Binary(data))) => {
                                    // Accept either raw datagram or [u16 len]-framed binary payload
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
                                            let caps = if let Ok(mut input) = state.input.lock() {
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
                                            let inp = state.input.clone();
                                            let med = state.media.clone();
                                            let res_json = tokio::task::spawn_blocking(move || {
                                                crate::rpc::handle_rpc(&json, &inp, &med)
                                            })
                                            .await
                                            .unwrap_or_else(|_| r#"{"ok":false,"error":"RPC task failed"}"#.to_string());
                                            let resp = Message::RpcRes { req_id, json: res_json }.encode_framed();
                                            let _ = ws_tx.send(WsMsg::Binary(resp.to_vec())).await;
                                        }
                                        Ok(msg) => {
                                            if player_slot == 0 {
                                                if let Ok(mut input) = state.input.lock() {
                                                    player_slot = input.allocate_player();
                                                }
                                            }
                                            if let Ok(mut input) = state.input.lock() {
                                                input.handle_message(player_slot, msg);
                                            }
                                        }
                                        Err(e) => debug!("[Cloud] Decode error: {e}"),
                                    }
                                }
                                Some(Ok(WsMsg::Close(_))) | None => break,
                                Some(Err(e)) => {
                                    warn!("[Cloud] Stream error: {e}");
                                    break;
                                }
                                _ => {}
                            }
                        }
                        rumble = rumble_rx.recv() => {
                            if let Ok(ev) = rumble {
                                let frame = Message::Rumble(ev).encode_framed();
                                if ws_tx.send(WsMsg::Binary(frame.to_vec())).await.is_err() {
                                    break;
                                }
                            }
                        }
                    }
                }

                if player_slot > 0 {
                    if let Ok(mut input) = state.input.lock() {
                        input.release_player(player_slot);
                    }
                }
                warn!("[Cloud] Disconnected from relay, reconnecting in 5s...");
            }
            Err(e) => {
                warn!("[Cloud] Connection failed ({e}), retrying in 5s...");
            }
        }
        tokio::time::sleep(Duration::from_secs(5)).await;
    }
}
