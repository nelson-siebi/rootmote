use crate::rpc::LiveMediaState;
use qrcode::render::svg;
use qrcode::QrCode;
use serde_json::json;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tracing::info;

pub struct DashboardInfo {
    pub pc_name: String,
    pub local_ip: String,
    pub tcp_port: u16,
    pub udp_port: u16,
    pub pin: u32,
    pub pairing_uri: String,
    pub gamepad_active: bool,
    pub cloud_enabled: bool,
}

/// Ultra-lightweight local HTTP server (0% idle CPU, zero extra dependencies)
/// serving the RootMote PC Desktop Dashboard on http://127.0.0.1:9879.
pub async fn run_desktop_ui(port: u16, info_data: DashboardInfo, media: LiveMediaState) {
    let listener = match TcpListener::bind(("127.0.0.1", port)).await {
        Ok(l) => l,
        Err(_) => return,
    };
    info!("PC Desktop Interface available at http://127.0.0.1:{port}");

    let qr_svg = QrCode::new(info_data.pairing_uri.as_bytes())
        .map(|c| {
            c.render::<svg::Color>()
                .min_dimensions(210, 210)
                .dark_color(svg::Color("#0c0e12"))
                .light_color(svg::Color("#f2f5fa"))
                .build()
        })
        .unwrap_or_default();

    let html = format!(
        r##"<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>RootMote PC — {pc_name}</title>
<style>
  :root {{ --bg:#0c0e12; --surf:#141820; --raised:#1c222d; --border:#283142; --txt:#f2f5fa; --mut:#94a3b8; --sig:#00e599; --sigd:#0d3327; }}
  * {{ box-sizing:border-box; margin:0; padding:0; }}
  body {{ font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif; background:var(--bg); color:var(--txt); padding:28px; }}
  .wrap {{ max-width:860px; margin:0 auto; }}
  header {{ display:flex; align-items:center; justify-content:space-between; padding-bottom:18px; border-bottom:1px solid var(--border); margin-bottom:24px; }}
  .brand {{ font-size:20px; font-weight:700; display:flex; align-items:center; gap:10px; }}
  .dot {{ width:10px; height:10px; border-radius:50%; background:var(--sig); }}
  .grid {{ display:grid; grid-template-columns:280px 1fr; gap:20px; }}
  @media (max-width:720px) {{ .grid {{ grid-template-columns:1fr; }} }}
  .panel {{ background:var(--surf); border:1px solid var(--border); border-radius:14px; padding:20px; }}
  .qr {{ background:#f2f5fa; padding:12px; border-radius:12px; display:flex; justify-content:center; margin:14px 0; }}
  .kv {{ display:flex; justify-content:space-between; padding:10px 0; border-bottom:1px solid rgba(40,49,66,0.55); font-size:13.5px; }}
  .kv:last-child {{ border-bottom:none; }}
  .k {{ color:var(--mut); }}
  .v {{ font-weight:600; font-variant-numeric:tabular-nums; }}
  .pill {{ padding:3px 10px; border-radius:99px; font-size:12px; font-weight:600; background:var(--sigd); color:var(--sig); border:1px solid rgba(0,229,153,0.4); }}
  h2 {{ font-size:15px; font-weight:600; margin-bottom:10px; }}
  .hint {{ font-size:12.5px; color:var(--mut); line-height:1.5; margin-top:10px; }}
</style>
</head>
<body>
  <div class="wrap">
    <header>
      <div class="brand"><span class="dot"></span> RootMote PC · {pc_name}</div>
      <span class="pill">Actif · Veille 0 % CPU</span>
    </header>
    <div class="grid">
      <div class="panel" style="text-align:center">
        <h2>Appairage rapide QR</h2>
        <div class="qr">{qr_svg}</div>
        <div class="v" style="font-size:22px;color:var(--sig);letter-spacing:2px">{pin}</div>
        <p class="hint">Ouvrez RootMote sur votre téléphone : ce PC est détecté automatiquement en 1 clic sur le Wi-Fi.</p>
      </div>
      <div class="panel">
        <h2>État des connexions & services</h2>
        <div class="kv"><span class="k">Adresse IP Wi-Fi</span><span class="v">{local_ip}</span></div>
        <div class="kv"><span class="k">Ports LAN (TCP / UDP)</span><span class="v">{tcp_port} / {udp_port}</span></div>
        <div class="kv"><span class="k">Découverte Wi-Fi 1-Clic</span><span class="v" style="color:var(--sig)">Active (UDP 9878 + mDNS)</span></div>
        <div class="kv"><span class="k">Tunnel USB (ADB)</span><span class="v" style="color:var(--sig)">Automatique</span></div>
        <div class="kv"><span class="k">Bluetooth RFCOMM</span><span class="v" style="color:var(--sig)">Actif</span></div>
        <div class="kv"><span class="k">Relais Internet Cloud</span><span class="v">{cloud_status}</span></div>
        <div class="kv"><span class="k">Manettes (J1–J4)</span><span class="v">{gp_status}</span></div>
        <div class="kv"><span class="k">Écran Mobile (Miroir)</span><span class="v"><a href="/mirror" style="color:var(--sig)">Ouvrir le miroir live →</a></span></div>
        <div class="kv"><span class="k">Caméra Mobile (Webcam)</span><span class="v"><a href="/camera" style="color:var(--sig)">Ouvrir la webcam live →</a></span></div>
        <p class="hint">Vous pouvez fermer cette fenêtre : RootMote continue de tourner silencieusement en arrière-plan sans consommer de CPU.</p>
      </div>
    </div>
  </div>
</body>
</html>"##,
        pc_name = info_data.pc_name,
        qr_svg = qr_svg,
        pin = info_data.pin,
        local_ip = info_data.local_ip,
        tcp_port = info_data.tcp_port,
        udp_port = info_data.udp_port,
        cloud_status = if info_data.cloud_enabled {
            "Connecté (Internet)"
        } else {
            "Local uniquement (--cloud-url)"
        },
        gp_status = if info_data.gamepad_active {
            "Xbox 360 XInput (4 joueurs)"
        } else {
            "Mode Universel sans pilote (4 joueurs)"
        }
    );

    let mirror_html = r##"<!DOCTYPE html>
<html lang="fr"><head><meta charset="UTF-8"/><title>RootMote — Écran Mobile en Direct</title>
<style>
  body{margin:0;background:#0c0e12;color:#f2f5fa;font-family:system-ui,sans-serif;display:flex;flex-direction:column;align-items:center;padding:18px;gap:12px}
  .bar{display:flex;gap:10px;align-items:center}
  a,button{background:#141820;color:#f2f5fa;border:1px solid #283142;padding:7px 14px;border-radius:8px;cursor:pointer;text-decoration:none;font-size:13px}
  button:hover,a:hover{border-color:#00e599;color:#00e599}
  img{max-height:82vh;max-width:95vw;border-radius:16px;border:1px solid #283142;background:#000}
</style></head>
<body>
  <div class="bar">
    <a href="/">← Tableau de bord PC</a>
    <button onclick="sendEv('back')">Retour</button>
    <button onclick="sendEv('home')">Accueil</button>
    <span id="st" style="font-size:12px;color:#94a3b8">En attente du partage mobile...</span>
  </div>
  <img id="scr" alt="Écran Mobile" />
<script>
  const img = document.getElementById('scr');
  const st = document.getElementById('st');
  async function tick(){
    try{
      const r = await fetch('/api/mobile_frame.jpg?t=' + Date.now());
      if(r.ok){
        const blob = await r.blob();
        if(blob.size > 0){
          const url = URL.createObjectURL(blob);
          const old = img.src;
          img.src = url;
          if(old && old.startsWith('blob:')) URL.revokeObjectURL(old);
          st.textContent = 'Direct actif';
        }
      }
    }catch{}
    setTimeout(tick, 110);
  }
  async function sendEv(kind, nx=0.5, ny=0.5){
    await fetch('/api/mobile_event?kind=' + kind + '&nx=' + nx + '&ny=' + ny);
  }
  img.addEventListener('click', (e)=>{
    const rect = img.getBoundingClientRect();
    const nx = (e.clientX - rect.left) / rect.width;
    const ny = (e.clientY - rect.top) / rect.height;
    sendEv('tap', nx.toFixed(4), ny.toFixed(4));
  });
  tick();
</script></body></html>"##.to_string();

    let camera_html = r##"<!DOCTYPE html>
<html lang="fr"><head><meta charset="UTF-8"/><title>RootMote — Caméra Mobile Live (Webcam)</title>
<style>
  body{margin:0;background:#0c0e12;color:#f2f5fa;font-family:system-ui,sans-serif;display:flex;flex-direction:column;align-items:center;padding:18px;gap:12px}
  .bar{display:flex;gap:12px;align-items:center}
  a{background:#141820;color:#f2f5fa;border:1px solid #283142;padding:7px 14px;border-radius:8px;text-decoration:none;font-size:13px}
  a:hover{border-color:#00e599;color:#00e599}
  code{background:#141820;border:1px solid #283142;padding:4px 8px;border-radius:6px;color:#00e599;font-size:12px}
  img{max-height:80vh;max-width:95vw;border-radius:16px;border:1px solid #283142;background:#000}
</style></head>
<body>
  <div class="bar">
    <a href="/">← Tableau de bord PC</a>
    <span>Flux OBS / VLC (MJPEG) : <code>http://127.0.0.1:9879/api/mobile_camera.mjpeg</code></span>
  </div>
  <img src="/api/mobile_camera.mjpeg" alt="En attente de la caméra mobile..." />
</body></html>"##.to_string();

    loop {
        if let Ok((mut stream, _)) = listener.accept().await {
            let body = html.clone();
            let m_html = mirror_html.clone();
            let c_html = camera_html.clone();
            let med = media.clone();
            tokio::spawn(async move {
                let mut req_buf = [0u8; 1024];
                let n = stream.read(&mut req_buf).await.unwrap_or(0);
                let req_str = String::from_utf8_lossy(&req_buf[..n]);
                let first_line = req_str.lines().next().unwrap_or("");
                let path = first_line.split_whitespace().nth(1).unwrap_or("/");

                if path.starts_with("/api/mobile_camera.mjpeg") {
                    let hdr = b"HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=rootmote_frame\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";
                    if stream.write_all(hdr).await.is_err() {
                        return;
                    }
                    loop {
                        let bytes = med.mobile_camera_jpeg.read().map(|g| g.clone()).unwrap_or_default();
                        if !bytes.is_empty() {
                            let part_hdr = format!(
                                "--rootmote_frame\r\nContent-Type: image/jpeg\r\nContent-Length: {}\r\n\r\n",
                                bytes.len()
                            );
                            if stream.write_all(part_hdr.as_bytes()).await.is_err()
                                || stream.write_all(&bytes).await.is_err()
                                || stream.write_all(b"\r\n").await.is_err()
                            {
                                break;
                            }
                        }
                        tokio::time::sleep(std::time::Duration::from_millis(90)).await;
                    }
                } else if path.starts_with("/api/mobile_frame.jpg") {
                    let bytes = med.mobile_screen_jpeg.read().map(|g| g.clone()).unwrap_or_default();
                    if bytes.is_empty() {
                        let _ = stream.write_all(b"HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n").await;
                    } else {
                        let hdr = format!(
                            "HTTP/1.1 200 OK\r\nContent-Type: image/jpeg\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
                            bytes.len()
                        );
                        let _ = stream.write_all(hdr.as_bytes()).await;
                        let _ = stream.write_all(&bytes).await;
                    }
                } else if path.starts_with("/api/mobile_event") {
                    let query = path.split('?').nth(1).unwrap_or("");
                    let mut kind = "tap";
                    let mut nx = 0.5f64;
                    let mut ny = 0.5f64;
                    for kv in query.split('&') {
                        let mut p = kv.splitn(2, '=');
                        match (p.next(), p.next()) {
                            (Some("kind"), Some(v)) => kind = v,
                            (Some("nx"), Some(v)) => nx = v.parse().unwrap_or(0.5),
                            (Some("ny"), Some(v)) => ny = v.parse().unwrap_or(0.5),
                            _ => {}
                        }
                    }
                    if let Ok(mut q) = med.pending_mobile_events.lock() {
                        q.push(json!({ "kind": kind, "nx": nx, "ny": ny }));
                    }
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else {
                    let page = if path.starts_with("/mirror") {
                        &m_html
                    } else if path.starts_with("/camera") {
                        &c_html
                    } else {
                        &body
                    };
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        page.len(),
                        page
                    );
                    let _ = stream.write_all(resp.as_bytes()).await;
                }
            });
        }
    }
}
