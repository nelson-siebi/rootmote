use clap::Parser;
use rand::Rng;

#[derive(Parser, Debug, Clone)]
#[command(
    name = "rootmote-server",
    version,
    about = "RootMote — Ultra-low-latency PC Remote & Virtual Gamepad Server"
)]
pub struct Config {
    /// TCP port for control, pairing, USB (ADB reverse), and reliable input
    #[arg(long, default_value_t = 9876)]
    pub tcp_port: u16,

    /// UDP port for ultra-low-latency mouse & gamepad packets on Wi-Fi
    #[arg(long, default_value_t = 9877)]
    pub udp_port: u16,

    /// 6-digit pairing PIN (auto-generated if omitted)
    #[arg(long)]
    pub pin: Option<u32>,

    /// Custom PC display name shown on Android
    #[arg(long)]
    pub name: Option<String>,

    /// Disable automatic USB ADB reverse monitor
    #[arg(long, default_value_t = false)]
    pub no_usb: bool,

    /// Disable Bluetooth RFCOMM listener
    #[arg(long, default_value_t = false)]
    pub no_bluetooth: bool,

    /// Disable mDNS Wi-Fi auto-discovery
    #[arg(long, default_value_t = false)]
    pub no_mdns: bool,

    /// Optional RootMote Cloud Relay URL for Internet remote access (e.g. https://relay.example.com)
    #[arg(long, env = "ROOTMOTE_CLOUD_URL")]
    pub cloud_url: Option<String>,

    /// JWT token from your RootMote account for Internet remote access
    #[arg(long, env = "ROOTMOTE_CLOUD_TOKEN")]
    pub cloud_token: Option<String>,

    /// Stable device ID for Internet pairing (defaults to PC name)
    #[arg(long, env = "ROOTMOTE_DEVICE_ID")]
    pub device_id: Option<String>,

    /// Run silently in the background (0% idle CPU, ideal for OS startup)
    #[arg(long, default_value_t = false)]
    pub silent: bool,

    /// Local PC Desktop Dashboard HTTP port
    #[arg(long, default_value_t = 9879)]
    pub ui_port: u16,
}

impl Config {
    pub fn resolved_pin(&self) -> u32 {
        self.pin
            .unwrap_or_else(|| rand::thread_rng().gen_range(100_000..=999_999))
    }

    pub fn resolved_name(&self) -> String {
        if let Some(ref name) = self.name {
            return name.clone();
        }
        std::env::var("COMPUTERNAME")
            .or_else(|_| std::env::var("HOSTNAME"))
            .unwrap_or_else(|_| "RootMote-PC".to_string())
    }
}
