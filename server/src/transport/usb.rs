use std::time::Duration;
use tokio::process::Command;
use tracing::{debug, info};

/// Watches for Android devices connected via USB and automatically runs `adb reverse`
/// so the phone can connect directly to `127.0.0.1:<tcp_port>` with sub-millisecond latency.
pub async fn run_usb_adb_monitor(tcp_port: u16) {
    let mut last_device_count: usize = 0;

    loop {
        if let Ok(out) = Command::new("adb").arg("devices").output().await {
            if out.status.success() {
                let stdout = String::from_utf8_lossy(&out.stdout);
                let devices: Vec<&str> = stdout
                    .lines()
                    .skip(1)
                    .filter(|l| l.ends_with("\tdevice"))
                    .collect();

                if !devices.is_empty() && devices.len() != last_device_count {
                    let spec = format!("tcp:{tcp_port}");
                    match Command::new("adb")
                        .args(["reverse", &spec, &spec])
                        .output()
                        .await
                    {
                        Ok(res) if res.status.success() => {
                            info!(
                                "USB ADB reverse active for {} device(s) (phone -> 127.0.0.1:{tcp_port})",
                                devices.len()
                            );
                        }
                        Ok(res) => {
                            let err = String::from_utf8_lossy(&res.stderr);
                            debug!("adb reverse warning: {err}");
                        }
                        Err(e) => debug!("adb reverse failed: {e}"),
                    }
                }
                last_device_count = devices.len();
            }
        }
        tokio::time::sleep(Duration::from_secs(3)).await;
    }
}
