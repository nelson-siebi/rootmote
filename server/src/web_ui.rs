use crate::rpc::LiveMediaState;
use crate::transport::cloud::{CloudManager, DEFAULT_CLOUD_URL};
use qrcode::render::svg;
use qrcode::QrCode;
use serde_json::json;
use std::collections::HashMap;
use std::net::IpAddr;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};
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
pub async fn run_desktop_ui(
    port: u16,
    info_data: DashboardInfo,
    media: LiveMediaState,
    peer_slots: Arc<Mutex<HashMap<IpAddr, u8>>>,
    cloud_mgr: Arc<CloudManager>,
) {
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
<html lang="fr" data-theme="dark">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>RootMote PC — {pc_name}</title>
<style>
  :root,[data-theme="dark"] {{ --bg:#07090d; --bg-glow:rgba(0,229,153,0.08); --surf:rgba(17,21,29,0.92); --raised:#181f2c; --border:rgba(148,163,184,0.16); --border-strong:rgba(0,229,153,0.38); --txt:#f8fafc; --mut:#94a3b8; --sig:#00e599; --sig-ink:#031e14; --sigd:rgba(0,229,153,0.12); --amb:#f59e0b; --shadow:0 18px 42px rgba(0,0,0,0.42); }}
  [data-theme="light"] {{ --bg:#f3f6fb; --bg-glow:rgba(5,150,105,0.09); --surf:rgba(255,255,255,0.94); --raised:#eef3f9; --border:rgba(15,23,42,0.10); --border-strong:rgba(5,150,105,0.36); --txt:#0f172a; --mut:#475569; --sig:#059669; --sig-ink:#ffffff; --sigd:rgba(5,150,105,0.12); --amb:#d97706; --shadow:0 14px 34px rgba(15,23,42,0.08); }}
  * {{ box-sizing:border-box; margin:0; padding:0; }}
  body {{ font-family:"Segoe UI",-apple-system,BlinkMacSystemFont,Roboto,Inter,sans-serif; background:radial-gradient(900px 420px at 12% -6%,var(--bg-glow),transparent 62%),radial-gradient(760px 380px at 94% 0%,rgba(56,189,248,0.06),transparent 60%),var(--bg); color:var(--txt); padding:28px 24px 40px; min-height:100vh; transition:background-color .25s ease,color .25s ease; }}
  .wrap {{ max-width:960px; margin:0 auto; }}
  header {{ display:flex; align-items:center; justify-content:space-between; flex-wrap:wrap; gap:14px; padding:14px 18px; border-radius:16px; background:var(--surf); border:1px solid var(--border); box-shadow:var(--shadow); backdrop-filter:blur(12px); margin-bottom:22px; }}
  .brand {{ font-size:18px; font-weight:800; letter-spacing:-0.02em; display:flex; align-items:center; gap:11px; }}
  .dot {{ width:10px; height:10px; border-radius:50%; background:var(--sig); box-shadow:0 0 0 4px var(--sigd); transition:transform .25s ease; }}
  .pill-group {{ display:inline-flex; background:var(--raised); border:1px solid var(--border); border-radius:11px; padding:3px; gap:2px; }}
  .pill-btn {{ border:0; background:transparent; color:var(--mut); padding:5px 10px; border-radius:8px; font-size:12px; font-weight:600; cursor:pointer; transition:all .18s ease; }}
  .pill-btn:hover {{ color:var(--txt); }}
  .pill-btn.active {{ background:var(--surf); color:var(--txt); box-shadow:0 2px 8px rgba(0,0,0,0.16); }}
  .grid {{ display:grid; grid-template-columns:292px 1fr; gap:20px; align-items:start; }}
  .grid.connected {{ grid-template-columns:1fr; }}
  @media (max-width:760px) {{ .grid {{ grid-template-columns:1fr; }} body {{ padding:16px 14px 28px; }} }}
  .panel {{ background:var(--surf); border:1px solid var(--border); border-radius:18px; padding:22px; box-shadow:var(--shadow); backdrop-filter:blur(10px); transition:border-color .22s ease,transform .22s ease; }}
  .panel:hover {{ border-color:var(--border-strong); }}
  .qr {{ background:#ffffff; padding:14px; border-radius:14px; display:flex; justify-content:center; margin:14px 0 16px; box-shadow:0 8px 24px rgba(0,0,0,0.18); }}
  .kv {{ display:flex; justify-content:space-between; align-items:center; gap:12px; padding:11px 0; border-bottom:1px solid var(--border); font-size:13.5px; }}
  .kv:last-child {{ border-bottom:none; }}
  .k {{ color:var(--mut); font-weight:500; }}
  .v {{ font-weight:700; font-variant-numeric:tabular-nums; text-align:right; }}
  .pill {{ padding:5px 12px; border-radius:99px; font-size:12px; font-weight:700; background:var(--sigd); color:var(--sig); border:1px solid var(--border-strong); }}
  .warn-box {{ margin-top:14px; padding:13px 15px; border-radius:12px; border:1px solid var(--amb); background:rgba(245,158,11,0.11); font-size:12.5px; line-height:1.55; }}
  .btn {{ display:inline-flex; align-items:center; justify-content:center; gap:6px; background:var(--sig); color:var(--sig-ink); border:0; border-radius:10px; padding:9px 15px; font-weight:700; font-size:13px; text-decoration:none; cursor:pointer; transition:transform .16s ease,filter .16s ease; }}
  .btn:hover {{ transform:translateY(-1px); filter:brightness(1.06); }}
  .btn:active {{ transform:translateY(0); }}
  .btn.sec {{ background:var(--raised); color:var(--txt); border:1px solid var(--border); }}
  .btn.sec:hover {{ border-color:var(--border-strong); }}
  .tools-grid {{ display:grid; grid-template-columns:repeat(auto-fit,minmax(220px,1fr)); gap:14px; margin-top:18px; }}
  .tool-card {{ background:var(--raised); border:1px solid var(--border); border-radius:14px; padding:17px; display:flex; flex-direction:column; gap:9px; transition:border-color .2s ease,transform .2s ease; }}
  .tool-card:hover {{ border-color:var(--border-strong); transform:translateY(-2px); }}
  h2 {{ font-size:15.5px; font-weight:800; letter-spacing:-0.015em; margin-bottom:12px; }}
  .hint {{ font-size:12.5px; color:var(--mut); line-height:1.55; margin-top:10px; }}
</style>
</head>
<body>
  <div class="wrap">
    <header>
      <div class="brand"><span class="dot"></span> RootMote PC · {pc_name}</div>
      <div style="display:flex;align-items:center;gap:10px;">
        <div class="pill-group">
          <button class="pill-btn" data-theme-btn="system">Auto</button>
          <button class="pill-btn" data-theme-btn="light">Clair</button>
          <button class="pill-btn" data-theme-btn="dark">Sombre</button>
        </div>
        <button id="checkUpdBtn" class="btn sec" style="padding:5px 11px;font-size:12px;" onclick="checkPcUpdate(true)">Vérifier MAJ</button>
        <span id="connPill" class="pill">En attente de connexion...</span>
      </div>
    </header>

    <div id="mainGrid" class="grid">
      <div id="qrPanel" class="panel" style="text-align:center">
        <h2>Appairage rapide QR</h2>
        <div class="qr">{qr_svg}</div>
        <div class="v" style="font-size:22px;color:var(--sig);letter-spacing:2px">{pin}</div>
        <p class="hint">Scannez avec l'app RootMote ou ouvrez l'onglet <strong>Appareils</strong> sur le même Wi-Fi / USB.</p>
      </div>

      <div class="panel">
        <h2 id="panelTitle">Connexion PC prête</h2>
        <div class="kv"><span class="k">Adresse IP Wi-Fi</span><span class="v">{local_ip}</span></div>
        <div class="kv"><span class="k">Ports LAN (TCP / UDP)</span><span class="v">{tcp_port} / {udp_port}</span></div>
        <div class="kv"><span class="k">Découverte Wi-Fi / USB / BT</span><span class="v" style="color:var(--sig)">Active (0% CPU)</span></div>
        <div class="kv"><span class="k">Relais Internet Cloud</span><span id="cloudStatusVal" class="v">{cloud_status}</span></div>
        <div class="kv"><span class="k">Manettes (J1–J4)</span><span class="v">{gp_status}</span></div>

        {vigem_alert}

        <div id="pcUpdateBanner" style="display:none;margin-top:14px;padding:12px 14px;border-radius:10px;background:rgba(16,185,129,0.12);border:1px solid var(--sig);">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap;">
            <div>
              <div style="font-weight:700;font-size:13px;">Mise à jour PC disponible</div>
              <div id="pcUpdateSub" style="font-size:12px;color:var(--mut);">Une nouvelle version de RootMote est prête.</div>
            </div>
            <div style="display:flex;gap:8px;align-items:center;">
              <button id="pcUpdateBtn" class="btn" style="background:var(--sig);color:var(--sig-ink);border:0;" onclick="installPcUpdate()">Installer automatiquement</button>
              <button class="btn" style="padding:6px 10px;font-size:12px;" onclick="dismissPcUpdate()">Ignorer</button>
            </div>
          </div>
        </div>
        <div id="pendingBanner" style="display:none;margin-top:14px;padding:12px 14px;border-radius:10px;background:rgba(56,189,248,0.12);border:1px solid #38bdf8;">
          <div style="font-size:13px;font-weight:700;margin-bottom:8px;">Demande de connexion Internet : <span id="pendingDevName"></span></div>
          <div style="display:flex;gap:8px;">
            <button class="btn" style="background:var(--sig);color:var(--sig-ink);border:0;" onclick="resolvePending(true)">Accepter</button>
            <button class="btn" onclick="resolvePending(false)">Refuser</button>
          </div>
        </div>

        <div id="cloudBox" style="margin-top:16px;padding-top:14px;border-top:1px solid var(--border);">
          <h2 style="margin-bottom:8px;">Connexion Internet (Cloud RootMote)</h2>
          <div id="cloudLoggedOut">
            <p class="hint" style="margin-top:0;margin-bottom:10px;">Connectez ce PC une seule fois à votre compte RootMote pour le piloter à distance par Internet sans aucune commande.</p>
            <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-bottom:8px;">
              <input id="clEmail" type="email" placeholder="Email RootMote" style="background:var(--bg);color:var(--txt);border:1px solid var(--border);border-radius:8px;padding:8px 10px;font-size:13px;" />
              <input id="clPass" type="password" placeholder="Mot de passe" style="background:var(--bg);color:var(--txt);border:1px solid var(--border);border-radius:8px;padding:8px 10px;font-size:13px;" />
            </div>
            <button class="btn" style="background:var(--sig);color:var(--sig-ink);border:0;width:100%;" onclick="cloudLogin()">Activer la connexion Internet automatique</button>
            <div id="clErr" style="font-size:12px;color:#f87171;margin-top:6px;"></div>
          </div>
          <div id="cloudLoggedIn" style="display:none;">
            <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin-bottom:10px;">
              <span style="font-size:13px;">Compte lié : <strong id="clEmailLbl"></strong></span>
              <button class="btn" style="padding:5px 10px;font-size:12px;" onclick="cloudDisconnect()">Déconnecter</button>
            </div>
            <label style="display:flex;align-items:center;gap:8px;font-size:12.5px;cursor:pointer;margin-bottom:10px;">
              <input id="clAutoAccept" type="checkbox" onchange="toggleAutoAccept(this.checked)" />
              Connexion automatique par Internet (si décoché : popup de validation avant chaque connexion)
            </label>
            <div style="background:var(--bg);border:1px solid var(--border);border-radius:10px;padding:10px 12px;">
              <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:6px;margin-bottom:8px;">
                <span style="font-size:12.5px;color:var(--mut);">ID de partage PC : <strong id="clShareId" style="color:var(--txt);"></strong></span>
              </div>
              <label style="display:flex;align-items:center;gap:8px;font-size:12.5px;cursor:pointer;margin-bottom:6px;">
                <input id="clAllowGuest" type="checkbox" onchange="saveGuestAccess()" />
                Autoriser un autre utilisateur à se connecter via Internet
              </label>
              <label style="display:flex;align-items:center;gap:8px;font-size:12.5px;cursor:pointer;margin-bottom:8px;">
                <input id="clRequirePin" type="checkbox" onchange="saveGuestAccess()" />
                Exiger un code à 4 chiffres (défaut : 0000 ; décocher = sans code)
              </label>
              <div id="clPinRow" style="display:flex;gap:8px;align-items:center;">
                <input id="clAccessPin" type="text" maxlength="4" inputmode="numeric" placeholder="0000" style="width:92px;text-align:center;letter-spacing:4px;font-weight:700;background:var(--card);color:var(--txt);border:1px solid var(--border);border-radius:8px;padding:6px 10px;font-size:14px;" />
                <button class="btn" style="padding:6px 12px;font-size:12px;background:var(--sig);color:var(--sig-ink);border:0;" onclick="saveGuestAccess()">Enregistrer le code</button>
                <span id="clPinSaved" style="font-size:12px;color:var(--sig);"></span>
              </div>
            </div>
          </div>
        </div>

        <div id="connectedTools" style="display:none;margin-top:18px;padding-top:16px;border-top:1px solid var(--border);">
          <h2>Appareil connecté — Outils interactifs</h2>
          <div class="tools-grid">
            <div class="tool-card">
              <strong>Écran Mobile Live</strong>
              <span class="hint" style="margin:0;">Aperçu direct de votre téléphone connecté.</span>
              <img id="dashScreenThumb" src="" alt="Aperçu mobile" style="display:none;width:100%;max-height:160px;object-fit:contain;border-radius:8px;background:#000;border:1px solid var(--border);" />
              <div style="display:flex;gap:6px;flex-wrap:wrap;">
                <button class="btn" style="padding:5px 10px;font-size:12px;background:var(--sig);color:var(--sig-ink);border:0;" onclick="requestDashMirror()">Prévisualiser ici</button>
                <button id="stopMirrorBtn" class="btn sec" style="display:none;padding:5px 10px;font-size:12px;" onclick="stopDashMirror()">Arrêter</button>
                <a href="/mirror" class="btn sec" style="padding:5px 10px;font-size:12px;">Plein écran →</a>
              </div>
            </div>
            <div class="tool-card">
              <strong>Caméra Mobile (OBS / VLC)</strong>
              <span class="hint" style="margin:0;">Utilisez le smartphone comme webcam HD sans fil.</span>
              <a href="/camera" class="btn">Ouvrir la webcam →</a>
            </div>
            <div class="tool-card">
              <strong>Transferts de fichiers</strong>
              <span class="hint" style="margin:0;">Réception sécurisée avec vérification SHA-256.</span>
              <label style="display:flex;align-items:center;gap:8px;font-size:12.5px;cursor:pointer;">
                <input id="autoAcc" type="checkbox" checked onchange="localStorage.setItem('rm_auto_accept', this.checked)" /> Accepter automatiquement
              </label>
            </div>
          </div>
        </div>

        <p class="hint">Vous pouvez fermer cette fenêtre : RootMote continue de tourner silencieusement sans terminal ni surcharge CPU · <a href="/api/logs" target="_blank" style="color:var(--sig);text-decoration:underline;">Voir les logs (rootmote.log)</a></p>
      </div>
    </div>
  </div>
<script>
  function applyTheme(mode) {{
    localStorage.setItem('rm_pc_theme', mode);
    const res = mode === 'system' ? (window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark') : mode;
    document.documentElement.setAttribute('data-theme', res);
    document.querySelectorAll('[data-theme-btn]').forEach(b => b.classList.toggle('active', b.dataset.themeBtn === mode));
  }}
  document.querySelectorAll('[data-theme-btn]').forEach(b => b.addEventListener('click', () => applyTheme(b.dataset.themeBtn)));
  applyTheme(localStorage.getItem('rm_pc_theme') || 'system');

  async function pollStatus() {{
    try {{
      const s = await (await fetch('/api/status')).json();
      const connected = (s.connected_count || 0) > 0;
      document.getElementById('qrPanel').style.display = connected ? 'none' : 'block';
      document.getElementById('mainGrid').classList.toggle('connected', connected);
      document.getElementById('connectedTools').style.display = connected ? 'block' : 'none';
      document.getElementById('connPill').textContent = connected
        ? s.connected_count + ' appareil(s) connecté(s) · J' + (s.slots || [1]).join(', J')
        : 'En attente de connexion...';
      document.getElementById('panelTitle').textContent = connected
        ? 'Session active avec votre téléphone'
        : 'Connexion PC prête';
      const clEl = document.getElementById('cloudStatusVal');
      if (clEl) {{
        clEl.textContent = s.cloud_connected
          ? 'Connecté (Internet actif)'
          : (s.cloud_enabled ? (s.cloud_error ? 'Erreur : ' + s.cloud_error : 'Connexion au relais...') : 'Local uniquement');
        clEl.style.color = s.cloud_connected ? 'var(--sig)' : (s.cloud_error ? '#f87171' : 'var(--mut)');
      }}
      document.getElementById('cloudLoggedOut').style.display = s.cloud_enabled ? 'none' : 'block';
      document.getElementById('cloudLoggedIn').style.display = s.cloud_enabled ? 'block' : 'none';
      if (s.cloud_enabled) {{
        document.getElementById('clEmailLbl').textContent = s.cloud_email || 'Connecté via clé';
        document.getElementById('clAutoAccept').checked = !!s.cloud_auto_accept;
        document.getElementById('clShareId').textContent = s.cloud_share_id || '';
        document.getElementById('clAllowGuest').checked = s.cloud_allow_guest !== false;
        document.getElementById('clRequirePin').checked = s.cloud_require_pin !== false;
        const pinInp = document.getElementById('clAccessPin');
        if (document.activeElement !== pinInp && s.cloud_access_pin) {{
          pinInp.value = s.cloud_access_pin;
        }}
        document.getElementById('clPinRow').style.display = s.cloud_require_pin !== false ? 'flex' : 'none';
      }}
      const pb = document.getElementById('pendingBanner');
      if (s.pending_device) {{
        pb.style.display = 'block';
        document.getElementById('pendingDevName').textContent = s.pending_device;
      }} else {{
        pb.style.display = 'none';
      }}
    }} catch (_) {{}}
    setTimeout(pollStatus, 1500);
  }}

  async function cloudLogin() {{
    const email = document.getElementById('clEmail').value.trim();
    const password = document.getElementById('clPass').value;
    const err = document.getElementById('clErr');
    err.textContent = '';
    try {{
      const r = await fetch('https://rootmote.izyboost.site/api/auth/login', {{
        method: 'POST',
        headers: {{ 'Content-Type': 'application/json' }},
        body: JSON.stringify({{ email, password }})
      }});
      const d = await r.json().catch(() => ({{}}));
      if (!r.ok || !d.token) {{
        err.textContent = d.error || 'Identifiants invalides';
        return;
      }}
      await fetch('/api/cloud/connect', {{
        method: 'POST',
        headers: {{ 'Content-Type': 'application/json' }},
        body: JSON.stringify({{ cloud_url: 'https://rootmote.izyboost.site', token: d.token, email }})
      }});
      pollStatus();
    }} catch (e) {{
      err.textContent = 'Erreur réseau vers rootmote.izyboost.site';
    }}
  }}

  async function cloudDisconnect() {{
    await fetch('/api/cloud/disconnect', {{ method: 'POST' }});
    pollStatus();
  }}

  async function toggleAutoAccept(val) {{
    await fetch('/api/cloud/auto_accept', {{
      method: 'POST',
      headers: {{ 'Content-Type': 'application/json' }},
      body: JSON.stringify({{ auto_accept: val }})
    }});
  }}

  async function saveGuestAccess() {{
    const allow_guest = document.getElementById('clAllowGuest').checked;
    const require_pin = document.getElementById('clRequirePin').checked;
    const access_pin = document.getElementById('clAccessPin').value.replace(/\D/g, '').slice(0, 4) || '0000';
    document.getElementById('clAccessPin').value = access_pin;
    document.getElementById('clPinRow').style.display = require_pin ? 'flex' : 'none';
    await fetch('/api/cloud/access', {{
      method: 'POST',
      headers: {{ 'Content-Type': 'application/json' }},
      body: JSON.stringify({{ access_pin, require_pin, allow_guest }})
    }});
    const lbl = document.getElementById('clPinSaved');
    lbl.textContent = 'Enregistré ✓';
    setTimeout(() => {{ lbl.textContent = ''; }}, 2000);
    pollStatus();
  }}

  function requestDashMirror() {{
    fetch('/api/mirror/request?active=1', {{ method: 'POST' }});
    const img = document.getElementById('dashScreenThumb');
    img.src = '/api/mobile_screen.mjpeg?t=' + Date.now();
    img.style.display = 'block';
    const sb = document.getElementById('stopMirrorBtn');
    if (sb) sb.style.display = 'inline-flex';
  }}

  function stopDashMirror() {{
    fetch('/api/mirror/request?active=0', {{ method: 'POST' }});
    const img = document.getElementById('dashScreenThumb');
    img.src = '';
    img.style.display = 'none';
    const sb = document.getElementById('stopMirrorBtn');
    if (sb) sb.style.display = 'none';
  }}

  async function resolvePending(allow) {{
    await fetch('/api/cloud/approve?allow=' + (allow ? '1' : '0'), {{ method: 'POST' }});
    pollStatus();
  }}

  async function checkPcUpdate(manual = false) {{
    const btn = document.getElementById('checkUpdBtn');
    if (manual && btn) {{
      btn.disabled = true;
      btn.textContent = 'Vérification...';
    }}
    try {{
      const [localR, remoteR] = await Promise.all([
        fetch('/api/update/info'),
        fetch('https://rootmote.izyboost.site/api/downloads')
      ]);
      if (!localR.ok || !remoteR.ok) {{
        if (manual && btn) btn.textContent = 'Erreur réseau';
        return;
      }}
      const loc = await localR.json();
      const rem = await remoteR.json();
      const remBuild = Number(rem.build_number || 0);
      const locBuild = Number(loc.build_number || 0);
      const key = remBuild > 0 ? ('build:' + remBuild) : (rem.setup_updated_at || '');
      if (!key) {{
        if (manual && btn) btn.textContent = 'À jour';
        return;
      }}
      if (!manual && localStorage.getItem('rm_pc_ack_ts') === key) return;
      let isNewer = false;
      if (remBuild > 0 && locBuild > 0) {{
        isNewer = remBuild > locBuild;
      }} else if (rem.setup_updated_at) {{
        const localMs = loc.build_ms || loc.exe_modified_ms || 0;
        const remoteMs = Date.parse(rem.setup_updated_at);
        if (localMs && remoteMs > localMs + 120000) isNewer = true;
      }}
      if (isNewer) {{
        window._rmPendingSetupTs = key;
        document.getElementById('pcUpdateBanner').style.display = 'block';
        document.getElementById('pcUpdateSub').textContent = 'Version ' + (rem.version || 'nouvelle') + (remBuild > 0 ? ' (build ' + remBuild + ')' : '') + ' prête à être installée en arrière-plan.';
        if (manual && btn) btn.textContent = 'MAJ disponible';
      }} else if (manual && btn) {{
        btn.textContent = 'Déjà à jour';
      }}
    }} catch (_) {{
      if (manual && btn) btn.textContent = 'Erreur réseau';
    }} finally {{
      if (manual && btn) {{
        setTimeout(() => {{
          btn.disabled = false;
          btn.textContent = 'Vérifier MAJ';
        }}, 2500);
      }}
    }}
  }}

  function dismissPcUpdate() {{
    if (window._rmPendingSetupTs) {{
      localStorage.setItem('rm_pc_ack_ts', window._rmPendingSetupTs);
    }}
    document.getElementById('pcUpdateBanner').style.display = 'none';
  }}

  async function installPcUpdate() {{
    if (window._rmPendingSetupTs) {{
      localStorage.setItem('rm_pc_ack_ts', window._rmPendingSetupTs);
    }}
    const btn = document.getElementById('pcUpdateBtn');
    const sub = document.getElementById('pcUpdateSub');
    btn.disabled = true;
    btn.textContent = 'Téléchargement...';
    sub.textContent = 'Téléchargement de RootMote-Setup.exe en cours...';
    try {{
      const r = await fetch('/api/update/install', {{ method: 'POST' }});
      if (!r.ok) {{
        btn.textContent = 'Erreur';
        btn.disabled = false;
        return;
      }}
      const pollUpd = setInterval(async () => {{
        try {{
          const sr = await fetch('/api/update/status');
          if (!sr.ok) return;
          const st = await sr.json();
          if (st.status) sub.textContent = st.status;
          if (st.status && st.status.startsWith('Erreur')) {{
            btn.textContent = 'Réessayer';
            btn.disabled = false;
            clearInterval(pollUpd);
          }} else if (st.status && st.status.includes('Installation')) {{
            btn.textContent = 'Installation...';
          }}
        }} catch (_) {{}}
      }}, 1000);
    }} catch (_) {{
      btn.textContent = 'Erreur';
      btn.disabled = false;
    }}
  }}

  pollStatus();
  checkPcUpdate();
</script>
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
            "Xbox 360 XInput actif (4 joueurs J1-J4)"
        } else {
            "Pilote ViGEmBus absent (Mode clavier)"
        },
        vigem_alert = if info_data.gamepad_active {
            ""
        } else {
            r##"<div class="warn-box"><strong>Manettes Xbox (Blur, FIFA, etc.) :</strong> Le pilote gratuit <strong>ViGEmBus</strong> n'est pas installé sur ce PC. Sans lui, les jeux ne détectent pas les manettes J1-J4. <a href="https://github.com/nefarius/ViGEmBus/releases/latest" target="_blank" style="color:var(--amb);font-weight:700;text-decoration:underline;">Télécharger ViGEmBus →</a></div>"##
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
    <button onclick="fetch('/api/camera/request?active=0')" style="background:#141820;color:#f87171;border:1px solid #283142;padding:6px 12px;border-radius:8px;cursor:pointer;font-size:12px;">Arrêter caméra</button>
  </div>
  <img src="/api/mobile_camera.mjpeg" alt="En attente de la caméra mobile..." />
</body></html>"##.to_string();

    loop {
        if let Ok((mut stream, _)) = listener.accept().await {
            let body = html.clone();
            let m_html = mirror_html.clone();
            let c_html = camera_html.clone();
            let med = media.clone();
            let peers = peer_slots.clone();
            let cloud = cloud_mgr.clone();
            tokio::spawn(async move {
                let mut raw_req = Vec::with_capacity(4096);
                let mut tmp = [0u8; 4096];
                let mut hdr_end: Option<usize> = None;
                let mut content_len: usize = 0;
                loop {
                    let n = match tokio::time::timeout(
                        std::time::Duration::from_millis(800),
                        stream.read(&mut tmp),
                    )
                    .await
                    {
                        Ok(Ok(n)) if n > 0 => n,
                        _ => break,
                    };
                    raw_req.extend_from_slice(&tmp[..n]);
                    if hdr_end.is_none() {
                        if let Some(pos) = raw_req.windows(4).position(|w| w == b"\r\n\r\n") {
                            hdr_end = Some(pos + 4);
                            let hdr_str = String::from_utf8_lossy(&raw_req[..pos]);
                            for line in hdr_str.lines() {
                                if let Some((k, v)) = line.split_once(':') {
                                    if k.trim().eq_ignore_ascii_case("content-length") {
                                        content_len = v.trim().parse().unwrap_or(0);
                                    }
                                }
                            }
                        }
                    }
                    if let Some(end) = hdr_end {
                        if raw_req.len() >= end + content_len {
                            break;
                        }
                    }
                    if raw_req.len() > 65536 {
                        break;
                    }
                }
                if raw_req.is_empty() {
                    return;
                }
                let split_at = hdr_end.unwrap_or(raw_req.len());
                let hdr_str = String::from_utf8_lossy(&raw_req[..split_at]);
                let first_line = hdr_str.lines().next().unwrap_or("");
                let path = first_line.split_whitespace().nth(1).unwrap_or("/");
                let req_body_bytes = if raw_req.len() > split_at {
                    &raw_req[split_at..]
                } else {
                    &[]
                };
                let req_body = String::from_utf8_lossy(req_body_bytes).trim().to_string();

                if path == "/favicon.ico" {
                    let _ = stream
                        .write_all(b"HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n")
                        .await;
                } else if path.starts_with("/api/cloud/connect") {
                    if let Ok(v) = serde_json::from_str::<serde_json::Value>(&req_body) {
                        let url = v.get("cloud_url").and_then(|s| s.as_str()).unwrap_or(DEFAULT_CLOUD_URL).to_string();
                        let tok = v.get("token").and_then(|s| s.as_str()).unwrap_or("").to_string();
                        let email = v.get("email").and_then(|s| s.as_str()).map(|s| s.to_string());
                        if !tok.is_empty() {
                            let auto = cloud.auto_accept.load(Ordering::Relaxed);
                            cloud.start_tunnel(url, tok, email, auto, true);
                        }
                    }
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else if path.starts_with("/api/cloud/disconnect") {
                    cloud.stop_tunnel();
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else if path.starts_with("/api/cloud/auto_accept") {
                    if let Ok(v) = serde_json::from_str::<serde_json::Value>(&req_body) {
                        let val = v.get("auto_accept").and_then(|b| b.as_bool()).unwrap_or(true);
                        cloud.set_auto_accept(val);
                    }
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else if path.starts_with("/api/cloud/access") {
                    if let Ok(v) = serde_json::from_str::<serde_json::Value>(&req_body) {
                        let pin = v.get("access_pin").and_then(|s| s.as_str()).unwrap_or("0000");
                        let req_pin = v.get("require_pin").and_then(|b| b.as_bool()).unwrap_or(true);
                        let allow_g = v.get("allow_guest").and_then(|b| b.as_bool()).unwrap_or(true);
                        cloud.set_guest_access(pin, req_pin, allow_g);
                    }
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else if path.starts_with("/api/cloud/approve") {
                    let allow = path.contains("allow=1");
                    cloud.resolve_pending(allow);
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else if path.starts_with("/api/logs") {
                    let log_path = std::env::current_exe()
                        .ok()
                        .and_then(|p| p.parent().map(|d| d.join("rootmote.log")))
                        .filter(|p| p.exists())
                        .unwrap_or_else(|| std::env::temp_dir().join("rootmote.log"));
                    let content = std::fs::read_to_string(&log_path)
                        .unwrap_or_else(|_| "Aucun log disponible pour le moment.".to_string());
                    let max_len = 16_384;
                    let tail = if content.len() > max_len {
                        let start = content.len() - max_len;
                        let safe = content
                            .char_indices()
                            .find(|(i, _)| *i >= start)
                            .map(|(i, _)| i)
                            .unwrap_or(0);
                        &content[safe..]
                    } else {
                        &content
                    };
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{tail}",
                        tail.len()
                    );
                    let _ = stream.write_all(resp.as_bytes()).await;
                } else if path.starts_with("/api/update/info") {
                    let exe_ms = std::env::current_exe()
                        .ok()
                        .and_then(|p| std::fs::metadata(p).ok())
                        .and_then(|m| m.modified().ok())
                        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                        .map(|d| d.as_millis() as u64)
                        .unwrap_or(0);
                    let build_ms = option_env!("ROOTMOTE_BUILD_MS")
                        .and_then(|s| s.parse::<u64>().ok())
                        .unwrap_or(exe_ms);
                    let build_number = option_env!("ROOTMOTE_BUILD_NUMBER")
                        .and_then(|s| s.parse::<u64>().ok())
                        .unwrap_or(0);
                    let payload = json!({
                        "build_ms": build_ms,
                        "build_number": build_number,
                        "exe_modified_ms": exe_ms,
                    })
                    .to_string();
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{}",
                        payload.len(),
                        payload
                    );
                    let _ = stream.write_all(resp.as_bytes()).await;
                } else if path.starts_with("/api/update/status") {
                    let st_path = std::env::temp_dir().join("rm_update_status.txt");
                    let msg = std::fs::read_to_string(st_path).unwrap_or_default();
                    let payload = json!({ "status": msg.trim() }).to_string();
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{}",
                        payload.len(),
                        payload
                    );
                    let _ = stream.write_all(resp.as_bytes()).await;
                } else if path.starts_with("/api/update/install") {
                    #[cfg(target_os = "windows")]
                    {
                        use std::os::windows::process::CommandExt;
                        let st_path = std::env::temp_dir().join("rm_update_status.txt");
                        let _ = std::fs::write(&st_path, "Téléchargement de RootMote-Setup.exe...");
                        std::thread::spawn(move || {
                            let ps = r#"[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $out = Join-Path $env:TEMP 'RootMote-Setup.exe'; $st = Join-Path $env:TEMP 'rm_update_status.txt'; try { Invoke-WebRequest -Uri 'https://github.com/nelson-siebi/rootmote/releases/latest/download/RootMote-Setup.exe' -OutFile $out -UseBasicParsing; Set-Content -Path $st -Value 'Installation en cours (redémarrage automatique)...'; Start-Process $out -ArgumentList '/SILENT' } catch { Set-Content -Path $st -Value ('Erreur téléchargement : ' + $_.Exception.Message) }"#;
                            let _ = std::process::Command::new("powershell")
                                .args(["-NoProfile", "-WindowStyle", "Hidden", "-Command", ps])
                                .creation_flags(0x08000000)
                                .spawn();
                        });
                    }
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else if path.starts_with("/api/status") {
                    let slots: Vec<u8> = peers
                        .lock()
                        .map(|m| m.values().copied().collect())
                        .unwrap_or_default();
                    let cl_email = cloud.email.lock().ok().and_then(|g| g.clone());
                    let cl_err = cloud.last_error.lock().ok().and_then(|g| g.clone());
                    let cl_pin = cloud
                        .access_pin
                        .lock()
                        .map(|g| g.clone())
                        .unwrap_or_else(|_| "0000".to_string());
                    let payload = json!({
                        "connected_count": slots.len(),
                        "slots": slots,
                        "cloud_enabled": cloud.enabled.load(Ordering::Relaxed),
                        "cloud_connected": cloud.connected.load(Ordering::Relaxed),
                        "cloud_email": cl_email,
                        "cloud_error": cl_err,
                        "cloud_auto_accept": cloud.auto_accept.load(Ordering::Relaxed),
                        "cloud_share_id": cloud.share_code(),
                        "cloud_access_pin": cl_pin,
                        "cloud_require_pin": cloud.require_pin.load(Ordering::Relaxed),
                        "cloud_allow_guest": cloud.allow_guest.load(Ordering::Relaxed),
                        "pending_device": cloud.pending_device(),
                    })
                    .to_string();
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{}",
                        payload.len(),
                        payload
                    );
                    let _ = stream.write_all(resp.as_bytes()).await;
                } else if path.starts_with("/api/camera/request") {
                    let active = !path.contains("active=0");
                    med.set_camera_requested(active);
                    if !active {
                        if let Ok(mut g) = med.mobile_camera_jpeg.write() {
                            g.clear();
                        }
                    }
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else if path.starts_with("/api/mirror/request") {
                    let active = !path.contains("active=0");
                    med.set_screen_requested(active);
                    if !active {
                        if let Ok(mut g) = med.mobile_screen_jpeg.write() {
                            g.clear();
                        }
                    }
                    let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok").await;
                } else if path.starts_with("/api/mobile_screen.mjpeg") {
                    med.set_screen_requested(true);
                    let hdr = b"HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=rootmote_frame\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";
                    if stream.write_all(hdr).await.is_err() {
                        med.set_screen_requested(false);
                        return;
                    }
                    loop {
                        if !med.requested_mobile_screen.load(Ordering::Relaxed) {
                            break;
                        }
                        med.set_screen_requested(true);
                        let bytes = med.mobile_screen_jpeg.read().map(|g| g.clone()).unwrap_or_default();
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
                        tokio::time::sleep(std::time::Duration::from_millis(65)).await;
                    }
                    med.set_screen_requested(false);
                    if let Ok(mut g) = med.mobile_screen_jpeg.write() {
                        g.clear();
                    }
                } else if path.starts_with("/api/mobile_camera.mjpeg") {
                    med.set_camera_requested(true);
                    let hdr = b"HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=rootmote_frame\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";
                    if stream.write_all(hdr).await.is_err() {
                        med.set_camera_requested(false);
                        return;
                    }
                    loop {
                        if !med.requested_mobile_camera.load(Ordering::Relaxed) {
                            break;
                        }
                        med.set_camera_requested(true);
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
                    med.set_camera_requested(false);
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
                        med.set_screen_requested(true);
                        &m_html
                    } else if path.starts_with("/camera") {
                        med.set_camera_requested(true);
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
                let _ = stream.flush().await;
                let _ = stream.shutdown().await;
            });
        }
    }
}
