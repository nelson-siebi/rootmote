use crate::protocol::Message;
use crate::transport::{handle_framed_stream, SharedState};
use anyhow::Result;
use mdns_sd::{ServiceDaemon, ServiceInfo};
use tokio::net::{TcpListener, UdpSocket};
use tracing::{debug, info, warn};

/// Runs the Wi-Fi LAN TCP control server (also used by USB ADB reverse on 127.0.0.1).
pub async fn run_tcp_server(port: u16, state: SharedState) -> Result<()> {
    let listener = TcpListener::bind(("0.0.0.0", port)).await?;
    info!("TCP server listening on 0.0.0.0:{port} (Wi-Fi + USB ADB reverse)");

    loop {
        let (socket, addr) = listener.accept().await?;
        let _ = socket.set_nodelay(true);
        let st = state.clone();
        let label = if addr.ip().is_loopback() {
            format!("USB/{addr}")
        } else {
            format!("WiFi/{addr}")
        };
        tokio::spawn(async move {
            let _ = handle_framed_stream(socket, label, Some(addr.ip()), st).await;
        });
    }
}

/// Runs the ultra-low-latency UDP server for 120-250Hz mouse/gamepad/gyro packets.
pub async fn run_udp_server(port: u16, state: SharedState) -> Result<()> {
    let socket = UdpSocket::bind(("0.0.0.0", port)).await?;
    info!("UDP real-time server listening on 0.0.0.0:{port}");

    let mut buf = [0u8; 1024];
    loop {
        let (len, peer) = socket.recv_from(&mut buf).await?;
        match Message::decode_datagram(&buf[..len]) {
            Ok(Message::Ping(ts)) => {
                let mut out = bytes::BytesMut::with_capacity(16);
                Message::Pong(ts).encode_datagram(&mut out);
                let _ = socket.send_to(&out, peer).await;
            }
            Ok(msg) => {
                let slot = state
                    .peer_slots
                    .lock()
                    .ok()
                    .and_then(|m| m.get(&peer.ip()).copied())
                    .unwrap_or(1);
                if let Ok(mut input) = state.input.lock() {
                    input.handle_message(slot, msg);
                }
            }
            Err(e) => {
                debug!("[UDP/{peer}] Malformed packet: {e}");
            }
        }
    }
}

/// Broadcasts a lightweight UDP discovery beacon on port 9878 every 1.5s
/// so Android phones automatically discover this PC on Wi-Fi for 1-tap pairing.
pub async fn run_udp_discovery_beacon(pc_name: String, tcp_port: u16, udp_port: u16, pin: u32) {
    let socket = match UdpSocket::bind("0.0.0.0:0").await {
        Ok(s) => s,
        Err(e) => {
            warn!("Discovery beacon socket error: {e}");
            return;
        }
    };
    if let Err(e) = socket.set_broadcast(true) {
        warn!("Discovery beacon set_broadcast failed: {e}");
        return;
    }

    let payload = format!(
        "ROOTMOTE|1|{}|{}|{}|{}",
        pc_name.replace('|', "_"),
        tcp_port,
        udp_port,
        pin
    );
    info!("Wi-Fi auto-discovery beacon active on UDP 9878");

    loop {
        let _ = socket.send_to(payload.as_bytes(), "255.255.255.255:9878").await;
        tokio::time::sleep(std::time::Duration::from_millis(1500)).await;
    }
}

/// Broadcasts `_rootmote._tcp.local.` over mDNS so Android auto-discovers this PC on Wi-Fi.
pub fn start_mdns_advertiser(pc_name: &str, ip: &str, tcp_port: u16, udp_port: u16) -> Option<ServiceDaemon> {
    let mdns = match ServiceDaemon::new() {
        Ok(d) => d,
        Err(e) => {
            warn!("mDNS daemon could not start: {e}");
            return None;
        }
    };

    let service_type = "_rootmote._tcp.local.";
    let instance_name = pc_name.replace('.', "-");
    let host_name = format!("{instance_name}.local.");
    let properties = [
        ("udp", udp_port.to_string()),
        ("os", std::env::consts::OS.to_string()),
        ("ver", "1".to_string()),
    ];

    match ServiceInfo::new(service_type, &instance_name, &host_name, ip, tcp_port, &properties[..]) {
        Ok(info) => {
            if let Err(e) = mdns.register(info) {
                warn!("mDNS registration failed: {e}");
                return None;
            }
            info!("mDNS broadcasting '{instance_name}' ({ip}:{tcp_port})");
            Some(mdns)
        }
        Err(e) => {
            warn!("mDNS ServiceInfo error: {e}");
            None
        }
    }
}

fn url_decode_lossy(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(h), Some(l)) = (
                (bytes[i + 1] as char).to_digit(16),
                (bytes[i + 2] as char).to_digit(16),
            ) {
                out.push(((h << 4) | l) as u8);
                i += 3;
                continue;
            }
        } else if bytes[i] == b'+' {
            out.push(b' ');
            i += 1;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

/// High-speed raw TCP/HTTP file transfer & HD screen server (PIN-protected on Wi-Fi).
pub async fn run_fast_file_server(
    port: u16,
    expected_pin: u32,
    media: crate::rpc::LiveMediaState,
) -> Result<()> {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let listener = TcpListener::bind(("0.0.0.0", port)).await?;
    info!("Fast Wi-Fi file & HD screen server listening on 0.0.0.0:{port} (PIN-protected)");

    loop {
        if let Ok((mut stream, _)) = listener.accept().await {
            let media = media.clone();
            tokio::spawn(async move {
                let mut hdr_buf = Vec::with_capacity(4096);
                let mut tmp = [0u8; 2048];
                let hdr_end;
                let mut content_len: usize = 0;
                let mut header_pin: Option<u32> = None;
                loop {
                    let n = match stream.read(&mut tmp).await {
                        Ok(n) if n > 0 => n,
                        _ => return,
                    };
                    hdr_buf.extend_from_slice(&tmp[..n]);
                    if let Some(pos) = hdr_buf.windows(4).position(|w| w == b"\r\n\r\n") {
                        hdr_end = Some(pos + 4);
                        let hdr_s = String::from_utf8_lossy(&hdr_buf[..pos]);
                        for line in hdr_s.lines() {
                            if let Some((k, v)) = line.split_once(':') {
                                let kt = k.trim();
                                if kt.eq_ignore_ascii_case("content-length") {
                                    content_len = v.trim().parse().unwrap_or(0);
                                } else if kt.eq_ignore_ascii_case("x-rootmote-pin") {
                                    header_pin = v.trim().parse::<u32>().ok();
                                }
                            }
                        }
                        break;
                    }
                    if hdr_buf.len() > 16384 {
                        return;
                    }
                }
                let Some(end) = hdr_end else { return; };
                let hdr_s = String::from_utf8_lossy(&hdr_buf[..end]);
                let first_line = hdr_s.lines().next().unwrap_or("");
                let mut parts = first_line.split_whitespace();
                let method = parts.next().unwrap_or("");
                let uri = parts.next().unwrap_or("/");
                let query = uri.split('?').nth(1).unwrap_or("");
                let mut target_path = String::new();
                let mut offset: u64 = 0;
                let mut q_param: u8 = 78;
                let mut w_param: u32 = 1280;
                let mut query_pin: Option<u32> = None;
                for kv in query.split('&') {
                    if let Some((k, v)) = kv.split_once('=') {
                        if k == "path" {
                            target_path = url_decode_lossy(v);
                        } else if k == "offset" {
                            offset = v.parse().unwrap_or(0);
                        } else if k == "q" {
                            q_param = v.parse().unwrap_or(78);
                        } else if k == "w" {
                            w_param = v.parse().unwrap_or(1280);
                        } else if k == "pin" {
                            query_pin = v.parse::<u32>().ok();
                        }
                    }
                }

                let provided_pin = header_pin.or(query_pin);
                if provided_pin != Some(expected_pin) {
                    let _ = stream
                        .write_all(b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 12\r\nConnection: close\r\n\r\nInvalid PIN\n")
                        .await;
                    return;
                }

                // High-speed raw binary upload for Mobile -> PC screen & camera (no 64KB RPC limit)
                if method == "POST"
                    && (uri.starts_with("/mobile_screen.jpg")
                        || uri.starts_with("/mobile_camera.jpg"))
                {
                    let is_camera = uri.starts_with("/mobile_camera.jpg");
                    const MAX_MOBILE_FRAME: usize = 2 * 1024 * 1024;
                    if content_len == 0 || content_len > MAX_MOBILE_FRAME {
                        let _ = stream
                            .write_all(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                            .await;
                        return;
                    }
                    let mut body = Vec::with_capacity(content_len);
                    body.extend_from_slice(&hdr_buf[end..]);
                    while body.len() < content_len {
                        let n = match stream.read(&mut tmp).await {
                            Ok(n) if n > 0 => n,
                            _ => return,
                        };
                        let take = (content_len - body.len()).min(n);
                        body.extend_from_slice(&tmp[..take]);
                    }
                    if is_camera {
                        if let Ok(mut guard) = media.mobile_camera_jpeg.write() {
                            *guard = body;
                        }
                        let resp_body = r#"{"ok":true}"#;
                        let hdr = format!(
                            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{resp_body}",
                            resp_body.len()
                        );
                        let _ = stream.write_all(hdr.as_bytes()).await;
                    } else {
                        if let Ok(mut guard) = media.mobile_screen_jpeg.write() {
                            *guard = body;
                        }
                        let events: Vec<serde_json::Value> = if let Ok(mut q) = media.pending_mobile_events.lock() {
                            std::mem::take(&mut *q)
                        } else {
                            Vec::new()
                        };
                        let resp_body = serde_json::json!({ "ok": true, "events": events }).to_string();
                        let hdr = format!(
                            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{resp_body}",
                            resp_body.len()
                        );
                        let _ = stream.write_all(hdr.as_bytes()).await;
                    }
                    return;
                }

                // High-speed raw JPEG screen frame (no Base64 overhead, no 44KB RPC limit)
                if method == "GET" && uri.starts_with("/screen.jpg") {
                    let q = q_param.clamp(25, 95);
                    let w = w_param.clamp(320, 1920);
                    let res = tokio::task::spawn_blocking(move || {
                        crate::rpc::capture_pc_screen_raw(q, w, 450_000)
                    })
                    .await;
                    match res {
                        Ok(Ok((bytes, _ow, _oh, sw, sh, cnx, cny, cvis))) => {
                            let hdr = format!(
                                "HTTP/1.1 200 OK\r\nContent-Type: image/jpeg\r\nContent-Length: {}\r\nCache-Control: no-store\r\nX-Stream-W: {sw}\r\nX-Stream-H: {sh}\r\nX-Cursor-Nx: {cnx:.4}\r\nX-Cursor-Ny: {cny:.4}\r\nX-Cursor-Visible: {}\r\nConnection: close\r\n\r\n",
                                bytes.len(),
                                if cvis { "1" } else { "0" }
                            );
                            let _ = stream.write_all(hdr.as_bytes()).await;
                            let _ = stream.write_all(&bytes).await;
                        }
                        Ok(Err(e)) => {
                            let hdr = format!(
                                "HTTP/1.1 500 Internal Server Error\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{e}",
                                e.len()
                            );
                            let _ = stream.write_all(hdr.as_bytes()).await;
                        }
                        Err(_) => {
                            let _ = stream.write_all(b"HTTP/1.1 500 Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").await;
                        }
                    }
                    return;
                }

                if target_path.is_empty() {
                    let _ = stream.write_all(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n").await;
                    return;
                }

                if method == "GET" && uri.starts_with("/download") {
                    use tokio::io::AsyncSeekExt;
                    let Ok(mut f) = tokio::fs::File::open(&target_path).await else {
                        let _ = stream.write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n").await;
                        return;
                    };
                    let size = f.metadata().await.map(|m| m.len()).unwrap_or(0);
                    let start = offset.min(size);
                    if start > 0 && f.seek(std::io::SeekFrom::Start(start)).await.is_err() {
                        let _ = stream.write_all(b"HTTP/1.1 500 Error\r\nContent-Length: 0\r\n\r\n").await;
                        return;
                    }
                    let rem = size.saturating_sub(start);
                    let hdr = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: {rem}\r\nConnection: close\r\n\r\n"
                    );
                    if stream.write_all(hdr.as_bytes()).await.is_err() {
                        return;
                    }
                    let _ = tokio::io::copy(&mut f, &mut stream).await;
                } else if method == "POST" && uri.starts_with("/upload") {
                    use tokio::io::AsyncSeekExt;
                    let p = std::path::Path::new(&target_path);
                    if let Some(parent) = p.parent() {
                        let _ = tokio::fs::create_dir_all(parent).await;
                    }
                    let mut opts = tokio::fs::OpenOptions::new();
                    opts.create(true).write(true);
                    if offset > 0 {
                        opts.read(true);
                    } else {
                        opts.truncate(true);
                    }
                    let Ok(mut f) = opts.open(p).await else {
                        let _ = stream.write_all(b"HTTP/1.1 500 Error\r\nContent-Length: 0\r\n\r\n").await;
                        return;
                    };
                    if offset > 0 && f.seek(std::io::SeekFrom::Start(offset)).await.is_err() {
                        let _ = stream.write_all(b"HTTP/1.1 500 Error\r\nContent-Length: 0\r\n\r\n").await;
                        return;
                    }
                    let already = &hdr_buf[end..];
                    let first_chunk = already.len().min(content_len);
                    if first_chunk > 0 && f.write_all(&already[..first_chunk]).await.is_err() {
                        return;
                    }
                    let mut remaining = content_len.saturating_sub(first_chunk);
                    let mut buf = vec![0u8; 65536];
                    while remaining > 0 {
                        let to_read = remaining.min(buf.len());
                        match stream.read(&mut buf[..to_read]).await {
                            Ok(n) if n > 0 => {
                                if f.write_all(&buf[..n]).await.is_err() {
                                    return;
                                }
                                remaining -= n;
                            }
                            _ => break,
                        }
                    }
                    let _ = f.flush().await;
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else {
                    let _ = stream.write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n").await;
                }
                let _ = stream.flush().await;
            });
        }
    }
}
