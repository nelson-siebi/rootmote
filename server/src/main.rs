#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod config;
mod input;
mod protocol;
mod rpc;
mod transport;
mod web_ui;

use anyhow::Result;
use clap::Parser;
use config::Config;
use input::InputEngine;
use qrcode::render::unicode;
use qrcode::QrCode;
use std::sync::{Arc, Mutex};
use tokio::sync::broadcast;
use tracing::info;
use transport::SharedState;

fn init_logging() {
    use std::io::Write;
    let log_path = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.join("rootmote.log")))
        .unwrap_or_else(|| std::env::temp_dir().join("rootmote.log"));

    let file = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&log_path)
        .or_else(|_| {
            std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(std::env::temp_dir().join("rootmote.log"))
        })
        .ok();

    if let Some(f) = file {
        let shared = Arc::new(Mutex::new(f));
        let panic_file = shared.clone();
        std::panic::set_hook(Box::new(move |info| {
            if let Ok(mut g) = panic_file.lock() {
                let _ = writeln!(g, "[PANIC] {info}");
                let _ = g.flush();
            }
        }));

        struct LogWriter(Arc<Mutex<std::fs::File>>);
        impl Write for LogWriter {
            fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
                if let Ok(mut g) = self.0.lock() {
                    let _ = g.write_all(buf);
                    let _ = g.flush();
                }
                Ok(buf.len())
            }
            fn flush(&mut self) -> std::io::Result<()> {
                if let Ok(mut g) = self.0.lock() {
                    let _ = g.flush();
                }
                Ok(())
            }
        }

        let writer_file = shared.clone();
        tracing_subscriber::fmt()
            .with_ansi(false)
            .with_env_filter(
                tracing_subscriber::EnvFilter::try_from_default_env()
                    .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info")),
            )
            .with_writer(move || LogWriter(writer_file.clone()))
            .init();
    } else {
        tracing_subscriber::fmt()
            .with_env_filter(
                tracing_subscriber::EnvFilter::try_from_default_env()
                    .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info")),
            )
            .init();
    }
}

#[tokio::main]
async fn main() -> Result<()> {
    #[cfg(target_os = "windows")]
    unsafe {
        windows_sys::Win32::UI::WindowsAndMessaging::SetProcessDPIAware();
    }
    let _ = rustls::crypto::ring::default_provider().install_default();
    init_logging();

    let cfg = Config::parse();

    // Single-instance guard: if background server is already running, just open the UI and exit.
    if std::net::TcpStream::connect(("127.0.0.1", cfg.ui_port)).is_ok() {
        if !cfg.silent {
            open_app_ui(cfg.ui_port);
        }
        return Ok(());
    }

    let pin = cfg.resolved_pin();
    let pc_name = cfg.resolved_name();
    let local_ip = local_ip_address::local_ip()
        .map(|ip| ip.to_string())
        .unwrap_or_else(|_| "127.0.0.1".to_string());

    let (rumble_tx, _) = broadcast::channel(32);
    let engine = InputEngine::new(rumble_tx.clone())?;
    let caps = engine.capabilities();

    let media = rpc::LiveMediaState::default();
    let state = SharedState {
        pin,
        udp_port: cfg.udp_port,
        input: Arc::new(Mutex::new(engine)),
        media: media.clone(),
        peer_slots: Arc::new(Mutex::new(std::collections::HashMap::new())),
        rumble_tx,
    };

    // Print connection banner & scannable QR Code
    let pairing_uri = format!(
        "rootmote://connect?ip={}&tcp={}&udp={}&pin={}&name={}",
        local_ip,
        cfg.tcp_port,
        cfg.udp_port,
        pin,
        pc_name.replace(' ', "_")
    );

    if !cfg.silent {
        println!("\n========================================================");
        println!("  RootMote Server v{} ({})", env!("CARGO_PKG_VERSION"), std::env::consts::OS);
        println!("========================================================");
        println!("  PC Name   : {pc_name}");
        println!("  Wi-Fi IP  : {local_ip} (TCP: {} / UDP: {})", cfg.tcp_port, cfg.udp_port);
        println!("  PC UI     : http://127.0.0.1:{}", cfg.ui_port);
        println!("  PIN Code  : {pin}");
        println!("  Gamepad   : {}", if caps & protocol::CAP_GAMEPAD != 0 { "Active (Xbox 360)" } else { "Universal Mode (Driverless 4P)" });
        println!("  USB Mode  : {}", if cfg.no_usb { "Disabled" } else { "Auto ADB Reverse" });
        println!("  Bluetooth : {}", if cfg.no_bluetooth { "Disabled" } else { "RFCOMM (Auto)" });
        println!("--------------------------------------------------------");
        if let Ok(code) = QrCode::new(pairing_uri.as_bytes()) {
            let image = code
                .render::<unicode::Dense1x2>()
                .dark_color(unicode::Dense1x2::Light)
                .light_color(unicode::Dense1x2::Dark)
                .build();
            println!("{image}");
        }
        println!("  URI: {pairing_uri}");
        println!("========================================================\n");
    }

    let dev_id = cfg
        .device_id
        .clone()
        .unwrap_or_else(|| pc_name.to_lowercase().replace(' ', "-"));
    let cloud_mgr = transport::cloud::CloudManager::new(pc_name.clone(), dev_id, state.clone());

    if let (Some(cloud_url), Some(cloud_token)) = (cfg.cloud_url.clone(), cfg.cloud_token.clone()) {
        cloud_mgr.start_tunnel(cloud_url, cloud_token, None, true, true);
    } else {
        cloud_mgr.start_saved_if_any();
    }

    // Spawn lightweight local PC Desktop Interface (http://127.0.0.1:9879)
    {
        let ui_info = web_ui::DashboardInfo {
            pc_name: pc_name.clone(),
            local_ip: local_ip.clone(),
            tcp_port: cfg.tcp_port,
            udp_port: cfg.udp_port,
            pin,
            pairing_uri: pairing_uri.clone(),
            gamepad_active: caps & protocol::CAP_GAMEPAD != 0,
            cloud_enabled: cloud_mgr.enabled.load(std::sync::atomic::Ordering::Relaxed),
        };
        let ui_port = cfg.ui_port;
        let ui_media = media.clone();
        let ui_peers = state.peer_slots.clone();
        let ui_cloud = cloud_mgr.clone();
        tokio::spawn(async move {
            web_ui::run_desktop_ui(ui_port, ui_info, ui_media, ui_peers, ui_cloud).await;
        });
    }

    let _mdns = if !cfg.no_mdns {
        transport::lan::start_mdns_advertiser(&pc_name, &local_ip, cfg.tcp_port, cfg.udp_port)
    } else {
        None
    };

    // Spawn USB ADB reverse monitor
    if !cfg.no_usb {
        let tcp_port = cfg.tcp_port;
        tokio::spawn(async move {
            transport::usb::run_usb_adb_monitor(tcp_port).await;
        });
    }

    // Spawn Bluetooth RFCOMM server
    if !cfg.no_bluetooth {
        let bt_state = state.clone();
        tokio::spawn(async move {
            transport::bluetooth::run_bluetooth_server(bt_state).await;
        });
    }

    // Spawn UDP discovery beacon (port 9878) for 1-tap Wi-Fi detection on Android
    {
        let beacon_name = pc_name.clone();
        let tcp_p = cfg.tcp_port;
        let udp_p = cfg.udp_port;
        tokio::spawn(async move {
            transport::lan::run_udp_discovery_beacon(beacon_name, tcp_p, udp_p, pin).await;
        });
    }

    // Spawn UDP real-time server
    let udp_port = cfg.udp_port;
    let udp_state = state.clone();
    tokio::spawn(async move {
        if let Err(e) = transport::lan::run_udp_server(udp_port, udp_state).await {
            tracing::error!("UDP server error: {e}");
        }
    });

    // Spawn high-speed Wi-Fi file, HD PC screen & HD mobile screen server (port 9880, PIN-protected)
    let file_media = media.clone();
    tokio::spawn(async move {
        if let Err(e) = transport::lan::run_fast_file_server(9880, pin, file_media).await {
            tracing::error!("Fast file server error: {e}");
        }
    });

    // Spawn TCP control server until Ctrl+C
    if !cfg.silent {
        let port = cfg.ui_port;
        tokio::spawn(async move {
            tokio::time::sleep(std::time::Duration::from_millis(350)).await;
            open_app_ui(port);
        });
    }
    let tcp_port = cfg.tcp_port;
    tokio::select! {
        res = transport::lan::run_tcp_server(tcp_port, state) => {
            if let Err(e) = res {
                tracing::error!("TCP server error: {e}");
            }
        }
        _ = tokio::signal::ctrl_c() => {
            info!("Shutting down RootMote server...");
        }
    }

    Ok(())
}

fn open_app_ui(port: u16) {
    let url = format!("http://127.0.0.1:{port}");
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let app_arg = format!("--app={url}");
        let launched = std::process::Command::new("msedge.exe")
            .args([&app_arg, "--window-size=980,720"])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn()
            .is_ok()
            || std::process::Command::new("chrome.exe")
                .args([&app_arg, "--window-size=980,720"])
                .creation_flags(CREATE_NO_WINDOW)
                .spawn()
                .is_ok();
        if !launched {
            let _ = std::process::Command::new("cmd")
                .args(["/C", "start", "", &url])
                .creation_flags(CREATE_NO_WINDOW)
                .spawn();
        }
    }
    #[cfg(target_os = "linux")]
    {
        let _ = std::process::Command::new("xdg-open").arg(&url).spawn();
    }
}
