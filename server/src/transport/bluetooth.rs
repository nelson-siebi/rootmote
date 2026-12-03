use crate::transport::SharedState;
use tracing::warn;

/// RootMote Bluetooth RFCOMM channel (standard SPP channel).
#[cfg(target_os = "linux")]
pub const BT_RFCOMM_CHANNEL: u32 = 4;

/// Runs a native Bluetooth RFCOMM SPP listener (Windows Winsock AF_BTH / Linux BlueZ AF_BLUETOOTH).
pub async fn run_bluetooth_server(state: SharedState) {
    let res = tokio::task::spawn_blocking(move || platform::accept_loop(state)).await;
    if let Err(e) = res {
        warn!("Bluetooth task stopped: {e}");
    }
}

#[cfg(target_os = "windows")]
mod platform {
    use crate::protocol::Message;
    use crate::transport::SharedState;
    use std::mem::{size_of, zeroed};
    use tracing::{debug, info, warn};
    use windows_sys::Win32::Devices::Bluetooth::{AF_BTH, BTHPROTO_RFCOMM, SOCKADDR_BTH};
    use windows_sys::Win32::Networking::WinSock::{
        accept, bind, closesocket, listen, recv, send, socket, WSAStartup, INVALID_SOCKET,
        SOCKET, SOCK_STREAM, WSADATA,
    };

    pub fn accept_loop(state: SharedState) {
        unsafe {
            let mut wsa: WSADATA = zeroed();
            if WSAStartup(0x0202, &mut wsa) != 0 {
                warn!("Bluetooth skipped: WSAStartup failed");
                return;
            }

            let sock = socket(AF_BTH as i32, SOCK_STREAM, BTHPROTO_RFCOMM as i32);
            if sock == INVALID_SOCKET {
                warn!("Bluetooth RFCOMM unavailable (no Bluetooth adapter active)");
                return;
            }

            let mut addr: SOCKADDR_BTH = zeroed();
            addr.addressFamily = AF_BTH;
            // BT_PORT_ANY (u32::MAX) lets Windows assign a free RFCOMM channel reliably
            addr.port = u32::MAX;

            if bind(
                sock,
                &addr as *const SOCKADDR_BTH as *const _,
                size_of::<SOCKADDR_BTH>() as i32,
            ) != 0
            {
                warn!("Bluetooth RFCOMM bind failed (ensure Bluetooth is enabled on Windows)");
                closesocket(sock);
                return;
            }

            if listen(sock, 2) != 0 {
                warn!("Bluetooth RFCOMM listen failed");
                closesocket(sock);
                return;
            }

            info!("Bluetooth RFCOMM server listening (auto-assigned channel)");

            loop {
                let client = accept(sock, std::ptr::null_mut(), std::ptr::null_mut());
                if client == INVALID_SOCKET {
                    break;
                }
                let st = state.clone();
                std::thread::spawn(move || handle_bt_client(client, st));
            }

            closesocket(sock);
        }
    }

    fn handle_bt_client(sock: SOCKET, state: SharedState) {
        info!("[Bluetooth] Client connected");
        let mut authenticated = false;
        let mut player_slot: u8 = 0;
        let mut len_buf = [0u8; 2];

        loop {
            if !recv_exact(sock, &mut len_buf) {
                break;
            }
            let frame_len = u16::from_le_bytes(len_buf) as usize;
            if frame_len == 0 || frame_len > 16_384 {
                break;
            }
            let mut payload = vec![0u8; frame_len];
            if !recv_exact(sock, &mut payload) {
                break;
            }

            match Message::decode_datagram(&payload) {
                Ok(Message::Hello {
                    proto_version,
                    pin,
                    device_name,
                }) => {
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
                        udp_port: 0,
                        capabilities: caps,
                    }
                    .encode_framed();
                    let _ = send_all(sock, &ack);
                    if valid {
                        authenticated = true;
                        info!("[Bluetooth] Paired with '{device_name}'");
                    } else {
                        break;
                    }
                }
                Ok(Message::Ping(ts)) => {
                    let pong = Message::Pong(ts).encode_framed();
                    let _ = send_all(sock, &pong);
                }
                Ok(msg) if authenticated => {
                    if let Ok(mut input) = state.input.lock() {
                        input.handle_message(player_slot, msg);
                    }
                }
                Err(e) => debug!("[Bluetooth] Decode error: {e}"),
                _ => {}
            }
        }

        if player_slot > 0 {
            if let Ok(mut input) = state.input.lock() {
                input.release_player(player_slot);
            }
        }
        unsafe {
            closesocket(sock);
        }
        info!("[Bluetooth] Client disconnected");
    }

    fn recv_exact(sock: SOCKET, buf: &mut [u8]) -> bool {
        let mut offset = 0;
        while offset < buf.len() {
            let n = unsafe {
                recv(
                    sock,
                    buf[offset..].as_mut_ptr(),
                    (buf.len() - offset) as i32,
                    0,
                )
            };
            if n <= 0 {
                return false;
            }
            offset += n as usize;
        }
        true
    }

    fn send_all(sock: SOCKET, buf: &[u8]) -> bool {
        let mut offset = 0;
        while offset < buf.len() {
            let n = unsafe { send(sock, buf[offset..].as_ptr(), (buf.len() - offset) as i32, 0) };
            if n <= 0 {
                return false;
            }
            offset += n as usize;
        }
        true
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use super::BT_RFCOMM_CHANNEL;
    use crate::protocol::Message;
    use crate::transport::SharedState;
    use std::mem::{size_of, zeroed};
    use tracing::{debug, info, warn};

    const AF_BLUETOOTH: i32 = 31;
    const BTPROTO_RFCOMM: i32 = 3;

    #[repr(C)]
    struct SockAddrRc {
        rc_family: u16,
        rc_bdaddr: [u8; 6],
        rc_channel: u8,
    }

    pub fn accept_loop(state: SharedState) {
        unsafe {
            let fd = libc::socket(AF_BLUETOOTH, libc::SOCK_STREAM, BTPROTO_RFCOMM);
            if fd < 0 {
                warn!("Bluetooth RFCOMM unavailable (BlueZ / adapter not active)");
                return;
            }

            let addr = SockAddrRc {
                rc_family: AF_BLUETOOTH as u16,
                rc_bdaddr: [0u8; 6],
                rc_channel: BT_RFCOMM_CHANNEL as u8,
            };

            if libc::bind(
                fd,
                &addr as *const SockAddrRc as *const libc::sockaddr,
                size_of::<SockAddrRc>() as libc::socklen_t,
            ) < 0
            {
                warn!("Bluetooth RFCOMM bind failed on channel {BT_RFCOMM_CHANNEL}");
                libc::close(fd);
                return;
            }

            if libc::listen(fd, 2) < 0 {
                warn!("Bluetooth RFCOMM listen failed");
                libc::close(fd);
                return;
            }

            info!("Bluetooth RFCOMM server listening on channel {BT_RFCOMM_CHANNEL}");

            loop {
                let mut peer: SockAddrRc = zeroed();
                let mut len = size_of::<SockAddrRc>() as libc::socklen_t;
                let client = libc::accept(
                    fd,
                    &mut peer as *mut SockAddrRc as *mut libc::sockaddr,
                    &mut len,
                );
                if client < 0 {
                    break;
                }
                let st = state.clone();
                std::thread::spawn(move || handle_bt_client(client, st));
            }

            libc::close(fd);
        }
    }

    fn handle_bt_client(fd: i32, state: SharedState) {
        info!("[Bluetooth] Client connected");
        let mut authenticated = false;
        let mut player_slot: u8 = 0;
        let mut len_buf = [0u8; 2];

        loop {
            if !read_exact_fd(fd, &mut len_buf) {
                break;
            }
            let frame_len = u16::from_le_bytes(len_buf) as usize;
            if frame_len == 0 || frame_len > 16_384 {
                break;
            }
            let mut payload = vec![0u8; frame_len];
            if !read_exact_fd(fd, &mut payload) {
                break;
            }

            match Message::decode_datagram(&payload) {
                Ok(Message::Hello {
                    proto_version,
                    pin,
                    device_name,
                }) => {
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
                        udp_port: 0,
                        capabilities: caps,
                    }
                    .encode_framed();
                    let _ = write_all_fd(fd, &ack);
                    if valid {
                        authenticated = true;
                        info!("[Bluetooth] Paired with '{device_name}'");
                    } else {
                        break;
                    }
                }
                Ok(Message::Ping(ts)) => {
                    let pong = Message::Pong(ts).encode_framed();
                    let _ = write_all_fd(fd, &pong);
                }
                Ok(msg) if authenticated => {
                    if let Ok(mut input) = state.input.lock() {
                        input.handle_message(player_slot, msg);
                    }
                }
                Err(e) => debug!("[Bluetooth] Decode error: {e}"),
                _ => {}
            }
        }

        if player_slot > 0 {
            if let Ok(mut input) = state.input.lock() {
                input.release_player(player_slot);
            }
        }
        unsafe {
            libc::close(fd);
        }
        info!("[Bluetooth] Client disconnected");
    }

    fn read_exact_fd(fd: i32, buf: &mut [u8]) -> bool {
        let mut offset = 0;
        while offset < buf.len() {
            let n = unsafe {
                libc::read(
                    fd,
                    buf[offset..].as_mut_ptr() as *mut libc::c_void,
                    buf.len() - offset,
                )
            };
            if n <= 0 {
                return false;
            }
            offset += n as usize;
        }
        true
    }

    fn write_all_fd(fd: i32, buf: &[u8]) -> bool {
        let mut offset = 0;
        while offset < buf.len() {
            let n = unsafe {
                libc::write(
                    fd,
                    buf[offset..].as_ptr() as *const libc::c_void,
                    buf.len() - offset,
                )
            };
            if n <= 0 {
                return false;
            }
            offset += n as usize;
        }
        true
    }
}
