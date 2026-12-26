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
    use windows_sys::core::GUID;
    use windows_sys::Win32::Devices::Bluetooth::{AF_BTH, BTHPROTO_RFCOMM, SOCKADDR_BTH};
    use windows_sys::Win32::Networking::WinSock::{
        accept, bind, closesocket, getsockname, listen, recv, send, socket, WSASetServiceW,
        WSAStartup, CSADDR_INFO, INVALID_SOCKET, RNRSERVICE_REGISTER, SOCKET, SOCKET_ADDRESS,
        SOCK_STREAM, WSADATA, WSAQUERYSETW,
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
            // Try fixed channel 4 first (matches Android fallback), otherwise BT_PORT_ANY
            addr.port = 4;
            if bind(
                sock,
                &addr as *const SOCKADDR_BTH as *const _,
                size_of::<SOCKADDR_BTH>() as i32,
            ) != 0
            {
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
            }

            if listen(sock, 2) != 0 {
                warn!("Bluetooth RFCOMM listen failed");
                closesocket(sock);
                return;
            }

            // Register SerialPortServiceClass_UUID (00001101-0000-1000-8000-00805F9B34FB) in Windows SDP
            let mut bound_addr: SOCKADDR_BTH = zeroed();
            let mut addr_len = size_of::<SOCKADDR_BTH>() as i32;
            if getsockname(
                sock,
                &mut bound_addr as *mut SOCKADDR_BTH as *mut _,
                &mut addr_len,
            ) == 0
            {
                let spp_guid = GUID {
                    data1: 0x00001101,
                    data2: 0x0000,
                    data3: 0x1000,
                    data4: [0x80, 0x00, 0x00, 0x80, 0x5F, 0x9B, 0x34, 0xFB],
                };
                let mut cs_addr = CSADDR_INFO {
                    LocalAddr: SOCKET_ADDRESS {
                        lpSockaddr: &mut bound_addr as *mut SOCKADDR_BTH as *mut _,
                        iSockaddrLength: addr_len,
                    },
                    RemoteAddr: SOCKET_ADDRESS {
                        lpSockaddr: std::ptr::null_mut(),
                        iSockaddrLength: 0,
                    },
                    iSocketType: SOCK_STREAM,
                    iProtocol: BTHPROTO_RFCOMM as i32,
                };
                let mut svc_name: Vec<u16> = "RootMote\0".encode_utf16().collect();
                let mut qs: WSAQUERYSETW = zeroed();
                qs.dwSize = size_of::<WSAQUERYSETW>() as u32;
                qs.lpszServiceInstanceName = svc_name.as_mut_ptr();
                qs.lpServiceClassId = &spp_guid as *const GUID as *mut GUID;
                qs.dwNameSpace = 16; // NS_BTH
                qs.dwNumberOfCsAddrs = 1;
                qs.lpcsaBuffer = &mut cs_addr;
                let sdp_rc = WSASetServiceW(&qs, RNRSERVICE_REGISTER, 0);
                let bound_port = bound_addr.port;
                info!("Bluetooth RFCOMM server listening on channel {bound_port} (SDP rc={sdp_rc})");
            } else {
                info!("Bluetooth RFCOMM server listening");
            }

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
                Ok(Message::RpcReq { req_id, json }) if authenticated => {
                    let res_json = crate::rpc::handle_rpc(&json, &state.input, &state.media);
                    let resp = Message::RpcRes { req_id, json: res_json }.encode_framed();
                    let _ = send_all(sock, &resp);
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
                Ok(Message::RpcReq { req_id, json }) if authenticated => {
                    let res_json = crate::rpc::handle_rpc(&json, &state.input, &state.media);
                    let resp = Message::RpcRes { req_id, json: res_json }.encode_framed();
                    let _ = write_all_fd(fd, &resp);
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
