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
