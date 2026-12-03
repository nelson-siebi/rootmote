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

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info")),
        )
        .init();

    let cfg = Config::parse();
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
            cloud_enabled: cfg.cloud_url.is_some() && cfg.cloud_token.is_some(),
        };
        let ui_port = cfg.ui_port;
        let ui_media = media.clone();
        tokio::spawn(async move {
            web_ui::run_desktop_ui(ui_port, ui_info, ui_media).await;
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

    // Spawn Cloud Internet Tunnel if --cloud-url and --cloud-token are provided
    if let (Some(cloud_url), Some(cloud_token)) = (cfg.cloud_url.clone(), cfg.cloud_token.clone()) {
        let dev_id = cfg
            .device_id
            .clone()
            .unwrap_or_else(|| pc_name.to_lowercase().replace(' ', "-"));
        let name_clone = pc_name.clone();
        let cloud_state = state.clone();
        tokio::spawn(async move {
            transport::cloud::run_cloud_tunnel(cloud_url, cloud_token, dev_id, name_clone, cloud_state).await;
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

    // Run TCP control server until Ctrl+C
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
