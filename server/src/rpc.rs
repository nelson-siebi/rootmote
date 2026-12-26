use crate::input::InputEngine;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use image::codecs::jpeg::JpegEncoder;
use image::DynamicImage;
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs::{File, OpenOptions};
use std::io::{Cursor, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::time::UNIX_EPOCH;
use sysinfo::{Disks, System};

const MEDIA_REQ_TTL_MS: u64 = 8_000;

fn now_unix_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

#[derive(Clone, Default)]
pub struct LiveMediaState {
    pub mobile_screen_jpeg: Arc<RwLock<Vec<u8>>>,
    pub mobile_camera_jpeg: Arc<RwLock<Vec<u8>>>,
    pub pending_mobile_events: Arc<Mutex<Vec<Value>>>,
    pub requested_mobile_camera: Arc<AtomicBool>,
    pub requested_mobile_screen: Arc<AtomicBool>,
    pub last_camera_req_ms: Arc<AtomicU64>,
    pub last_screen_req_ms: Arc<AtomicU64>,
}

impl LiveMediaState {
    pub fn set_camera_requested(&self, active: bool) {
        self.requested_mobile_camera.store(active, Ordering::Relaxed);
        self.last_camera_req_ms
            .store(if active { now_unix_ms() } else { 0 }, Ordering::Relaxed);
    }

    pub fn set_screen_requested(&self, active: bool) {
        self.requested_mobile_screen.store(active, Ordering::Relaxed);
        self.last_screen_req_ms
            .store(if active { now_unix_ms() } else { 0 }, Ordering::Relaxed);
    }

    pub fn is_camera_requested(&self) -> bool {
        if !self.requested_mobile_camera.load(Ordering::Relaxed) {
            return false;
        }
        let last = self.last_camera_req_ms.load(Ordering::Relaxed);
        if last == 0 || now_unix_ms().saturating_sub(last) > MEDIA_REQ_TTL_MS {
            self.requested_mobile_camera.store(false, Ordering::Relaxed);
            return false;
        }
        true
    }

    pub fn is_screen_requested(&self) -> bool {
        if !self.requested_mobile_screen.load(Ordering::Relaxed) {
            return false;
        }
        let last = self.last_screen_req_ms.load(Ordering::Relaxed);
        if last == 0 || now_unix_ms().saturating_sub(last) > MEDIA_REQ_TTL_MS {
            self.requested_mobile_screen.store(false, Ordering::Relaxed);
            return false;
        }
        true
    }
}

#[derive(Deserialize)]
struct RpcCommand {
    cmd: String,
    #[serde(default)]
    path: Option<String>,
    #[serde(default)]
    text: Option<String>,
    #[serde(default)]
    action: Option<String>,
    #[serde(default)]
    offset: Option<u64>,
    #[serde(default)]
    size: Option<u64>,
    #[serde(default)]
    chunk_b64: Option<String>,
    #[serde(default)]
    expected_sha256: Option<String>,
    #[serde(default)]
    quality: Option<u8>,
    #[serde(default)]
    max_width: Option<u32>,
    #[serde(default)]
    nx: Option<f64>,
    #[serde(default)]
    ny: Option<f64>,
    #[serde(default)]
    jpeg_b64: Option<String>,
    #[serde(default)]
    pid: Option<u32>,
}

/// Executes a Phase 2/3/4 RPC command (Files, Transfers, System, Clipboard, Power, Screen)
/// and returns a JSON response string. Never panics.
pub fn handle_rpc(
    raw_json: &str,
    input: &Arc<Mutex<InputEngine>>,
    media: &LiveMediaState,
) -> String {
    let req: RpcCommand = match serde_json::from_str(raw_json) {
        Ok(r) => r,
        Err(e) => return json!({ "ok": false, "error": format!("Requête invalide: {e}") }).to_string(),
    };

    let result: Result<Value, String> = match req.cmd.as_str() {
        "sys.info" => Ok(get_system_info()),
        "system.processes" => Ok(list_processes()),
        "system.kill_process" => kill_process(req.pid.unwrap_or(0)),
        "sys.power" => handle_power(req.action.as_deref().unwrap_or("")),
        "clipboard.get" => get_clipboard().map(|t| json!({ "text": t })),
        "clipboard.set" => set_clipboard(req.text.as_deref().unwrap_or("")).map(|_| json!({})),
        "fs.roots" => Ok(get_fs_roots()),
        "fs.list" => list_dir(req.path.as_deref().unwrap_or("")),
        "fs.stat" => stat_path(req.path.as_deref().unwrap_or("")),
        "fs.mkdir" => make_dir(req.path.as_deref().unwrap_or("")),
        "fs.delete" => delete_path(req.path.as_deref().unwrap_or("")),
        // Phase 3: Resumable Chunked File Transfer with SHA-256 verification
        "transfer.read_chunk" => read_file_chunk(
            req.path.as_deref().unwrap_or(""),
            req.offset.unwrap_or(0),
            req.size.unwrap_or(32_768),
        ),
        "transfer.file_sha256" => compute_file_sha256(req.path.as_deref().unwrap_or("")),
        "transfer.upload_status" => upload_part_status(req.path.as_deref().unwrap_or("")),
        "transfer.write_chunk" => write_file_chunk(
            req.path.as_deref().unwrap_or(""),
            req.offset.unwrap_or(0),
            req.chunk_b64.as_deref().unwrap_or(""),
        ),
        "transfer.finish_upload" => finish_file_upload(
            req.path.as_deref().unwrap_or(""),
            req.expected_sha256.as_deref(),
        ),
        // Phase 4: Bidirectional Screen Sharing & Direct Touch Mouse Control
        "screen.capture" => capture_pc_screen(
            req.quality.unwrap_or(55),
            req.max_width.unwrap_or(800),
        ),
        "screen.touch_abs" => handle_screen_touch(
            input,
            req.nx.unwrap_or(0.5),
            req.ny.unwrap_or(0.5),
            req.action.as_deref().unwrap_or("move"),
        ),
        "screen.push_mobile_frame" => push_mobile_frame(
            media,
            req.jpeg_b64.as_deref().unwrap_or(""),
        ),
        // Phase 5: Bidirectional Live Camera (Mobile <-> PC + MJPEG stream)
        "camera.push_mobile_frame" => push_mobile_camera_frame(
            media,
            req.jpeg_b64.as_deref().unwrap_or(""),
        ),
        "media.poll_requests" => Ok(json!({
            "req_camera": media.is_camera_requested(),
            "req_screen": media.is_screen_requested(),
        })),
        "camera.capture_pc" => capture_pc_webcam(
            req.quality.unwrap_or(55),
            req.max_width.unwrap_or(640),
        ),
        "camera.stop_pc" => stop_pc_webcam(),
        other => Err(format!("Commande inconnue: {other}")),
    };

    match result {
        Ok(data) => json!({ "ok": true, "data": data }).to_string(),
        Err(e) => json!({ "ok": false, "error": e }).to_string(),
    }
}

fn get_system_info() -> Value {
    let mut sys = System::new_all();
    sys.refresh_cpu_usage();
    sys.refresh_memory();

    let cpu_usage = sys.global_cpu_usage();
    let cpu_cores = sys.cpus().len();
    let ram_total_mb = sys.total_memory() / (1024 * 1024);
    let ram_used_mb = sys.used_memory() / (1024 * 1024);
    let uptime_secs = System::uptime();
    let hostname = System::host_name().unwrap_or_else(|| "RootMote-PC".into());
    let os_name = System::long_os_version().unwrap_or_else(|| std::env::consts::OS.into());

    let disks = Disks::new_with_refreshed_list();
    let disk_list: Vec<Value> = disks
        .iter()
        .map(|d| {
            let total_gb = (d.total_space() as f64) / 1_073_741_824.0;
            let free_gb = (d.available_space() as f64) / 1_073_741_824.0;
            json!({
                "name": d.name().to_string_lossy(),
                "mount": d.mount_point().to_string_lossy(),
                "total_gb": (total_gb * 10.0).round() / 10.0,
                "free_gb": (free_gb * 10.0).round() / 10.0,
            })
        })
        .collect();

    json!({
        "hostname": hostname,
        "os": os_name,
        "cpu_usage": (cpu_usage * 10.0).round() / 10.0,
        "cpu_cores": cpu_cores,
        "ram_used_mb": ram_used_mb,
        "ram_total_mb": ram_total_mb,
        "uptime_secs": uptime_secs,
        "disks": disk_list,
    })
}

fn list_processes() -> Value {
    let mut sys = System::new_all();
    sys.refresh_processes(sysinfo::ProcessesToUpdate::All);
    let mut procs: Vec<Value> = sys
        .processes()
        .iter()
        .map(|(pid, p)| {
            let mem_mb = (p.memory() as f64) / 1_048_576.0;
            json!({
                "pid": pid.as_u32(),
                "name": p.name().to_string_lossy().to_string(),
                "cpu": (p.cpu_usage() * 10.0).round() / 10.0,
                "mem_mb": (mem_mb * 10.0).round() / 10.0,
            })
        })
        .collect();
    procs.sort_by(|a, b| {
        let ma = a.get("mem_mb").and_then(|v| v.as_f64()).unwrap_or(0.0);
        let mb = b.get("mem_mb").and_then(|v| v.as_f64()).unwrap_or(0.0);
        mb.partial_cmp(&ma).unwrap_or(std::cmp::Ordering::Equal)
    });
    procs.truncate(60);
    json!({ "processes": procs })
}

fn kill_process(pid: u32) -> Result<Value, String> {
    if pid == 0 {
        return Err("PID invalide".into());
    }
    let mut sys = System::new_all();
    sys.refresh_processes(sysinfo::ProcessesToUpdate::All);
    let spid = sysinfo::Pid::from_u32(pid);
    if let Some(p) = sys.process(spid) {
        if p.kill() {
            return Ok(json!({ "killed": pid }));
        }
        return Err(format!("Impossible d'arrêter le processus {pid} (droits insuffisants)."));
    }
    Err(format!("Processus {pid} introuvable."))
}

fn handle_power(action: &str) -> Result<Value, String> {
    #[cfg(target_os = "windows")]
    let status = match action {
        "lock" => Command::new("rundll32.exe")
            .args(["user32.dll,LockWorkStation"])
            .spawn(),
        "sleep" => Command::new("rundll32.exe")
            .args(["powrprof.dll,SetSuspendState", "0,1,0"])
            .spawn(),
        "restart" => Command::new("shutdown").args(["/r", "/t", "3"]).spawn(),
        "shutdown" => Command::new("shutdown").args(["/s", "/t", "3"]).spawn(),
        _ => return Err("Action alimentation inconnue".into()),
    };

    #[cfg(target_os = "linux")]
    let status = match action {
        "lock" => Command::new("loginctl").arg("lock-session").spawn(),
        "sleep" => Command::new("systemctl").arg("suspend").spawn(),
        "restart" => Command::new("systemctl").arg("reboot").spawn(),
        "shutdown" => Command::new("systemctl").arg("poweroff").spawn(),
        _ => return Err("Action alimentation inconnue".into()),
    };

    #[cfg(not(any(target_os = "windows", target_os = "linux")))]
    let status: std::io::Result<std::process::Child> = Err(std::io::Error::new(
        std::io::ErrorKind::Unsupported,
        "OS non supporté",
    ));

    status
        .map(|_| json!({ "triggered": action }))
        .map_err(|e| format!("Échec action '{action}': {e}"))
}

fn get_clipboard() -> Result<String, String> {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let out = Command::new("powershell")
            .args(["-NoProfile", "-Command", "Get-Clipboard -Raw"])
            .creation_flags(CREATE_NO_WINDOW)
            .output()
            .map_err(|e| format!("Clipboard Windows erreur: {e}"))?;
        Ok(String::from_utf8_lossy(&out.stdout).to_string())
    }

    #[cfg(target_os = "linux")]
    {
        if let Ok(out) = Command::new("wl-paste").arg("--no-newline").output() {
            if out.status.success() {
                return Ok(String::from_utf8_lossy(&out.stdout).to_string());
            }
        }
        let out = Command::new("xclip")
            .args(["-o", "-selection", "clipboard"])
            .output()
            .map_err(|_| "Installez wl-clipboard ou xclip sur Linux".to_string())?;
        Ok(String::from_utf8_lossy(&out.stdout).to_string())
    }

    #[cfg(not(any(target_os = "windows", target_os = "linux")))]
    Err("Non supporté".into())
}

fn set_clipboard(text: &str) -> Result<(), String> {
    use std::io::Write;
    use std::process::Stdio;

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let mut child = Command::new("clip.exe")
            .stdin(Stdio::piped())
            .creation_flags(CREATE_NO_WINDOW)
            .spawn()
            .map_err(|e| format!("clip.exe erreur: {e}"))?;
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(text.as_bytes());
        }
        let _ = child.wait();
        Ok(())
    }

    #[cfg(target_os = "linux")]
    {
        if let Ok(mut child) = Command::new("wl-copy").stdin(Stdio::piped()).spawn() {
            if let Some(mut stdin) = child.stdin.take() {
                let _ = stdin.write_all(text.as_bytes());
            }
            if child.wait().map(|s| s.success()).unwrap_or(false) {
                return Ok(());
            }
        }
        let mut child = Command::new("xclip")
            .args(["-i", "-selection", "clipboard"])
            .stdin(Stdio::piped())
            .spawn()
            .map_err(|_| "Installez wl-clipboard ou xclip sur Linux".to_string())?;
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(text.as_bytes());
        }
        let _ = child.wait();
        Ok(())
    }

    #[cfg(not(any(target_os = "windows", target_os = "linux")))]
    Err("Non supporté".into())
}

fn get_fs_roots() -> Value {
    let mut roots: Vec<Value> = Vec::new();

    #[cfg(target_os = "windows")]
    {
        if let Ok(profile) = std::env::var("USERPROFILE") {
            let base = PathBuf::from(&profile);
            for (label, sub) in [
                ("Bureau", "Desktop"),
                ("Téléchargements", "Downloads"),
                ("Documents", "Documents"),
            ] {
                let p = base.join(sub);
                if p.exists() {
                    roots.push(json!({ "name": label, "path": p.to_string_lossy(), "kind": "shortcut" }));
                }
            }
        }
        for letter in b'A'..=b'Z' {
            let drive = format!("{}:\\", letter as char);
            if Path::new(&drive).exists() {
                roots.push(json!({ "name": format!("Disque ({}:)", letter as char), "path": drive, "kind": "drive" }));
            }
        }
    }

    #[cfg(target_os = "linux")]
    {
        if let Ok(home) = std::env::var("HOME") {
            roots.push(json!({ "name": "Accueil (Home)", "path": home, "kind": "shortcut" }));
            let base = PathBuf::from(&home);
            for (label, sub) in [
                ("Bureau", "Desktop"),
                ("Téléchargements", "Downloads"),
                ("Documents", "Documents"),
            ] {
                let p = base.join(sub);
                if p.exists() {
                    roots.push(json!({ "name": label, "path": p.to_string_lossy(), "kind": "shortcut" }));
                }
            }
        }
        roots.push(json!({ "name": "Racine (/)", "path": "/", "kind": "drive" }));
    }

    json!({ "roots": roots })
}

fn list_dir(path_str: &str) -> Result<Value, String> {
    if path_str.is_empty() {
        return Ok(get_fs_roots());
    }
    let dir_path = Path::new(path_str);
    let read = std::fs::read_dir(dir_path)
        .map_err(|e| format!("Impossible d'ouvrir '{path_str}': {e}"))?;

    let mut entries: Vec<(bool, String, Value)> = Vec::new();
    for entry in read.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        let full = entry.path().to_string_lossy().to_string();
        let meta = entry.metadata().ok();
        let is_dir = meta.as_ref().map(|m| m.is_dir()).unwrap_or(false);
        let size = meta.as_ref().map(|m| if is_dir { 0 } else { m.len() }).unwrap_or(0);
        let modified = meta
            .as_ref()
            .and_then(|m| m.modified().ok())
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_secs())
            .unwrap_or(0);

        entries.push((
            !is_dir, // folders first
            name.to_lowercase(),
            json!({
                "name": name,
                "path": full,
                "is_dir": is_dir,
                "size": size,
                "modified": modified,
            }),
        ));
    }

    entries.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    let total_count = entries.len();
    entries.truncate(250);
    let items: Vec<Value> = entries.into_iter().map(|(_, _, v)| v).collect();
    let parent = dir_path.parent().map(|p| p.to_string_lossy().to_string());

    Ok(json!({
        "path": path_str,
        "parent": parent,
        "total": total_count,
        "entries": items,
    }))
}

fn stat_path(path_str: &str) -> Result<Value, String> {
    let p = Path::new(path_str);
    let meta = std::fs::metadata(p).map_err(|e| format!("Introuvable: {e}"))?;
    let modified = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);
    Ok(json!({
        "path": path_str,
        "name": p.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
        "is_dir": meta.is_dir(),
        "size": meta.len(),
        "readonly": meta.permissions().readonly(),
        "modified": modified,
    }))
}

fn make_dir(path_str: &str) -> Result<Value, String> {
    std::fs::create_dir_all(path_str)
        .map(|_| json!({ "created": path_str }))
        .map_err(|e| format!("Création dossier impossible: {e}"))
}

fn delete_path(path_str: &str) -> Result<Value, String> {
    let p = Path::new(path_str);
    let res = if p.is_dir() {
        std::fs::remove_dir(p)
    } else {
        std::fs::remove_file(p)
    };
    res.map(|_| json!({ "deleted": path_str }))
        .map_err(|e| format!("Suppression impossible: {e}"))
}

// --- Phase 3: Resumable Chunked Transfer Engine ---

fn part_path_for(dest: &str) -> PathBuf {
    PathBuf::from(format!("{dest}.rootmote.part"))
}

fn read_file_chunk(path_str: &str, offset: u64, req_size: u64) -> Result<Value, String> {
    let chunk_size = req_size.clamp(4_096, 36_864) as usize;
    let mut f = File::open(path_str).map_err(|e| format!("Ouverture impossible: {e}"))?;
    let total_size = f
        .metadata()
        .map_err(|e| format!("Metadata erreur: {e}"))?
        .len();
    if offset >= total_size {
        return Ok(json!({
            "offset": offset,
            "total_size": total_size,
            "eof": true,
            "chunk_b64": "",
        }));
    }
    f.seek(SeekFrom::Start(offset))
        .map_err(|e| format!("Seek erreur: {e}"))?;
    let mut buf = vec![0u8; chunk_size];
    let n = f.read(&mut buf).map_err(|e| format!("Lecture erreur: {e}"))?;
    buf.truncate(n);
    let next_offset = offset + n as u64;
    Ok(json!({
        "offset": offset,
        "next_offset": next_offset,
        "total_size": total_size,
        "eof": next_offset >= total_size,
        "chunk_b64": B64.encode(&buf),
    }))
}

fn compute_file_sha256(path_str: &str) -> Result<Value, String> {
    let hex = sha256_of_path(Path::new(path_str))?;
    let size = std::fs::metadata(path_str).map(|m| m.len()).unwrap_or(0);
    Ok(json!({ "sha256": hex, "size": size }))
}

fn sha256_of_path(path: &Path) -> Result<String, String> {
    let mut f = File::open(path).map_err(|e| format!("Lecture SHA-256 impossible: {e}"))?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 65_536];
    loop {
        let n = f.read(&mut buf).map_err(|e| format!("Erreur lecture: {e}"))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    let digest = hasher.finalize();
    Ok(digest.iter().map(|b| format!("{b:02x}")).collect())
}

fn upload_part_status(dest_path: &str) -> Result<Value, String> {
    let part = part_path_for(dest_path);
    let existing = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
    Ok(json!({ "offset": existing }))
}

fn write_file_chunk(dest_path: &str, offset: u64, chunk_b64: &str) -> Result<Value, String> {
    let bytes = B64
        .decode(chunk_b64)
        .map_err(|e| format!("Chunk base64 invalide: {e}"))?;
    let part = part_path_for(dest_path);
    if let Some(parent) = part.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let mut f = OpenOptions::new()
        .create(true)
        .write(true)
        .open(&part)
        .map_err(|e| format!("Écriture .part impossible: {e}"))?;
    f.seek(SeekFrom::Start(offset))
        .map_err(|e| format!("Seek écriture impossible: {e}"))?;
    f.write_all(&bytes)
        .map_err(|e| format!("Erreur écriture chunk: {e}"))?;
    let written = offset + bytes.len() as u64;
    Ok(json!({ "written_offset": written }))
}

fn finish_file_upload(dest_path: &str, expected_sha256: Option<&str>) -> Result<Value, String> {
    let part = part_path_for(dest_path);
    if !part.exists() {
        return Err("Fichier temporaire .part introuvable".into());
    }
    let actual_sha = sha256_of_path(&part)?;
    if let Some(expected) = expected_sha256 {
        if !expected.is_empty() && !actual_sha.eq_ignore_ascii_case(expected) {
            return Err(format!(
                "Intégrité SHA-256 invalide (attendu {}, reçu {})",
                &expected[..expected.len().min(12)],
                &actual_sha[..12]
            ));
        }
    }
    let final_path = Path::new(dest_path);
    if final_path.exists() {
        let _ = std::fs::remove_file(final_path);
    }
    std::fs::rename(&part, final_path)
        .map_err(|e| format!("Finalisation fichier impossible: {e}"))?;
    Ok(json!({ "path": dest_path, "sha256": actual_sha, "verified": true }))
}

// --- Phase 4: Bidirectional Screen Sharing & Direct Touch Control ---

fn encode_jpeg_under_limit(
    dyn_img: DynamicImage,
    max_width: u32,
    quality: u8,
    max_bytes: usize,
    fast_filter: bool,
) -> Result<(Vec<u8>, u32, u32), String> {
    let orig_w = dyn_img.width();
    let orig_h = dyn_img.height();
    let filter = if fast_filter {
        image::imageops::FilterType::Nearest
    } else {
        image::imageops::FilterType::Triangle
    };

    let mut target_w = max_width.clamp(320, 1920);
    let mut jpeg_bytes = Vec::with_capacity(65_536);

    for attempt in 0..4 {
        let resized = if orig_w > target_w {
            let ratio = target_w as f32 / orig_w as f32;
            let target_h = ((orig_h as f32) * ratio).round().max(1.0) as u32;
            dyn_img.resize_exact(target_w, target_h, filter)
        } else {
            dyn_img.clone()
        };

        let rgb = resized.to_rgb8();
        let mut q = if attempt == 0 {
            quality.clamp(25, 95)
        } else {
            35
        };

        loop {
            jpeg_bytes.clear();
            let mut cursor = Cursor::new(&mut jpeg_bytes);
            let mut enc = JpegEncoder::new_with_quality(&mut cursor, q);
            enc.encode_image(&rgb)
                .map_err(|e| format!("Encodage JPEG erreur: {e}"))?;
            if jpeg_bytes.len() <= max_bytes {
                return Ok((jpeg_bytes, rgb.width(), rgb.height()));
            }
            if q <= 20 {
                break;
            }
            q = q.saturating_sub(15).max(20);
        }

        // Frame still exceeds transport limit; downscale further and retry.
        target_w = (target_w * 3 / 4).max(320);
    }

    Ok((jpeg_bytes, target_w, ((orig_h as f32) * (target_w as f32 / orig_w as f32)).round().max(1.0) as u32))
}

#[cfg(target_os = "windows")]
pub fn capture_pc_screen_raw(
    quality: u8,
    max_width: u32,
    max_bytes: usize,
) -> Result<(Vec<u8>, u32, u32, u32, u32, f64, f64, bool), String> {
    let monitors = xcap::Monitor::all().map_err(|e| format!("Capture écran impossible: {e}"))?;
    let monitor = monitors
        .into_iter()
        .find(|m| m.is_primary())
        .or_else(|| xcap::Monitor::all().ok().and_then(|mut v| v.pop()))
        .ok_or_else(|| "Aucun écran détecté".to_string())?;

    let rgba = monitor
        .capture_image()
        .map_err(|e| format!("Échec capture moniteur: {e}"))?;
    let orig_w = rgba.width();
    let orig_h = rgba.height();

    let (jpeg_bytes, stream_w, stream_h) = encode_jpeg_under_limit(
        DynamicImage::ImageRgba8(rgba),
        max_width,
        quality,
        max_bytes,
        false,
    )?;

    let mut pt = windows_sys::Win32::Foundation::POINT { x: 0, y: 0 };
    let has_cursor =
        unsafe { windows_sys::Win32::UI::WindowsAndMessaging::GetCursorPos(&mut pt) } != 0;
    let mon_x = monitor.x();
    let mon_y = monitor.y();
    let mon_w = orig_w.max(1) as i32;
    let mon_h = orig_h.max(1) as i32;
    let cursor_visible = has_cursor
        && pt.x >= mon_x
        && pt.x <= mon_x + mon_w
        && pt.y >= mon_y
        && pt.y <= mon_y + mon_h;
    let cursor_nx = ((pt.x - mon_x) as f64 / orig_w.max(1) as f64).clamp(0.0, 1.0);
    let cursor_ny = ((pt.y - mon_y) as f64 / orig_h.max(1) as f64).clamp(0.0, 1.0);

    Ok((
        jpeg_bytes,
        orig_w,
        orig_h,
        stream_w,
        stream_h,
        cursor_nx,
        cursor_ny,
        cursor_visible,
    ))
}

#[cfg(target_os = "windows")]
fn capture_pc_screen(quality: u8, max_width: u32) -> Result<Value, String> {
    // Keep raw JPEG <= 44_000 bytes so Base64 + JSON stays safely under the 65535-byte u16 frame limit.
    let (jpeg_bytes, orig_w, orig_h, stream_w, stream_h, cursor_nx, cursor_ny, cursor_visible) =
        capture_pc_screen_raw(quality, max_width, 44_000)?;

    Ok(json!({
        "width": orig_w,
        "height": orig_h,
        "stream_w": stream_w,
        "stream_h": stream_h,
        "cursor_nx": cursor_nx,
        "cursor_ny": cursor_ny,
        "cursor_visible": cursor_visible,
        "jpeg_b64": B64.encode(&jpeg_bytes),
    }))
}

#[cfg(not(target_os = "windows"))]
pub fn capture_pc_screen_raw(
    quality: u8,
    max_width: u32,
    max_bytes: usize,
) -> Result<(Vec<u8>, u32, u32, u32, u32, f64, f64, bool), String> {
    let tmp = std::env::temp_dir().join("rootmote_screen.jpg");
    let tmp_str = tmp.to_string_lossy().to_string();

    // Try Wayland (grim), then X11 (import / scrot / ffmpeg)
    let ok = Command::new("grim")
        .args(["-t", "jpeg", "-q", &quality.clamp(25, 95).to_string(), &tmp_str])
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
        || Command::new("scrot")
            .args(["-o", "-q", &quality.clamp(25, 95).to_string(), &tmp_str])
            .status()
            .map(|s| s.success())
            .unwrap_or(false)
        || Command::new("import")
            .args(["-window", "root", &tmp_str])
            .status()
            .map(|s| s.success())
            .unwrap_or(false);

    if !ok || !tmp.exists() {
        return Err("Installez grim (Wayland) ou scrot / imagemagick (X11) sur Linux pour le partage d'écran.".into());
    }

    let raw = std::fs::read(&tmp).map_err(|e| format!("Lecture capture: {e}"))?;
    let dyn_img = image::load_from_memory(&raw).map_err(|e| format!("Décodage image: {e}"))?;
    let orig_w = dyn_img.width();
    let orig_h = dyn_img.height();
    let (jpeg_bytes, stream_w, stream_h) =
        encode_jpeg_under_limit(dyn_img, max_width, quality, max_bytes, false)?;
    Ok((jpeg_bytes, orig_w, orig_h, stream_w, stream_h, 0.5, 0.5, false))
}

#[cfg(not(target_os = "windows"))]
fn capture_pc_screen(quality: u8, max_width: u32) -> Result<Value, String> {
    let (jpeg_bytes, orig_w, orig_h, stream_w, stream_h, _, _, _) =
        capture_pc_screen_raw(quality, max_width, 44_000)?;
    Ok(json!({
        "width": orig_w,
        "height": orig_h,
        "stream_w": stream_w,
        "stream_h": stream_h,
        "jpeg_b64": B64.encode(&jpeg_bytes),
    }))
}

fn handle_screen_touch(
    input: &Arc<Mutex<InputEngine>>,
    nx: f64,
    ny: f64,
    action: &str,
) -> Result<Value, String> {
    let mut eng = input.lock().map_err(|_| "InputEngine verrouillé".to_string())?;
    match action {
        "left" => eng.mouse_click_at(nx, ny, false),
        "right" => eng.mouse_click_at(nx, ny, true),
        "double" => {
            eng.mouse_click_at(nx, ny, false);
            eng.mouse_click_at(nx, ny, false);
        }
        _ => eng.mouse_move_abs(nx, ny),
    }
    Ok(json!({ "ok": true }))
}

fn push_mobile_frame(media: &LiveMediaState, jpeg_b64: &str) -> Result<Value, String> {
    if !jpeg_b64.is_empty() {
        let bytes = B64
            .decode(jpeg_b64)
            .map_err(|e| format!("Frame mobile invalide: {e}"))?;
        if let Ok(mut guard) = media.mobile_screen_jpeg.write() {
            *guard = bytes;
        }
    }
    let events: Vec<Value> = if let Ok(mut q) = media.pending_mobile_events.lock() {
        std::mem::take(&mut *q)
    } else {
        Vec::new()
    };
    Ok(json!({ "events": events }))
}

// --- Phase 5: Bidirectional Live Camera ---

fn push_mobile_camera_frame(media: &LiveMediaState, jpeg_b64: &str) -> Result<Value, String> {
    if !jpeg_b64.is_empty() {
        let bytes = B64
            .decode(jpeg_b64)
            .map_err(|e| format!("Frame caméra invalide: {e}"))?;
        if let Ok(mut guard) = media.mobile_camera_jpeg.write() {
            *guard = bytes;
        }
    }
    Ok(json!({ "ok": true }))
}

#[cfg(target_os = "windows")]
enum CamMsg {
    Capture(
        u8,
        u32,
        std::sync::mpsc::SyncSender<Result<Value, String>>,
    ),
    Stop,
}

#[cfg(target_os = "windows")]
fn webcam_sender() -> &'static std::sync::mpsc::SyncSender<CamMsg> {
    use nokhwa::pixel_format::RgbFormat;
    use nokhwa::utils::{CameraIndex, RequestedFormat, RequestedFormatType};
    use nokhwa::Camera;
    use std::sync::{mpsc, OnceLock};
    use std::time::Duration;

    static CAM_TX: OnceLock<mpsc::SyncSender<CamMsg>> = OnceLock::new();

    CAM_TX.get_or_init(|| {
        let (tx, rx) = mpsc::sync_channel::<CamMsg>(4);
        std::thread::spawn(move || {
            let mut cam_opt: Option<Camera> = None;
            loop {
                match rx.recv_timeout(Duration::from_secs(3)) {
                    Ok(CamMsg::Capture(q_in, w_in, reply)) => {
                        let res = (|| -> Result<Value, String> {
                            if cam_opt.is_none() {
                                let index = CameraIndex::Index(0);
                                let req = RequestedFormat::new::<RgbFormat>(
                                    RequestedFormatType::AbsoluteHighestFrameRate,
                                );
                                let mut cam = Camera::new(index.clone(), req)
                                    .or_else(|_| {
                                        Camera::new(
                                            index,
                                            RequestedFormat::new::<RgbFormat>(
                                                RequestedFormatType::None,
                                            ),
                                        )
                                    })
                                    .map_err(|e| {
                                        format!("Webcam PC introuvable ou occupée: {e}")
                                    })?;
                                cam.open_stream()
                                    .map_err(|e| format!("Ouverture webcam impossible: {e}"))?;
                                cam_opt = Some(cam);
                            }
                            let cam = cam_opt.as_mut().unwrap();
                            let frame = match cam.frame() {
                                Ok(f) => f,
                                Err(e) => {
                                    let _ = cam.stop_stream();
                                    cam_opt = None;
                                    return Err(format!("Capture webcam impossible: {e}"));
                                }
                            };
                            let decoded = frame
                                .decode_image::<RgbFormat>()
                                .map_err(|e| format!("Décodage webcam impossible: {e}"))?;

                            let w = decoded.width();
                            let h = decoded.height();
                            let raw = decoded.into_raw();
                            let rgb_buf = image::RgbImage::from_raw(w, h, raw)
                                .ok_or_else(|| "Buffer webcam invalide".to_string())?;
                            let dyn_img = DynamicImage::ImageRgb8(rgb_buf);

                            let target_w = w_in.clamp(320, 960);
                            let resized = if w > target_w {
                                let ratio = target_w as f32 / w as f32;
                                let target_h = ((h as f32) * ratio).round().max(1.0) as u32;
                                dyn_img.resize_exact(
                                    target_w,
                                    target_h,
                                    image::imageops::FilterType::Triangle,
                                )
                            } else {
                                dyn_img
                            };

                            let rgb = resized.to_rgb8();
                            let mut q = q_in.clamp(25, 85);
                            let mut jpeg_bytes = Vec::new();
                            loop {
                                jpeg_bytes.clear();
                                let mut cursor = Cursor::new(&mut jpeg_bytes);
                                let mut enc = JpegEncoder::new_with_quality(&mut cursor, q);
                                enc.encode_image(&rgb)
                                    .map_err(|e| format!("Encodage JPEG webcam: {e}"))?;
                                if jpeg_bytes.len() <= 45_000 || q <= 25 {
                                    break;
                                }
                                q = q.saturating_sub(15).max(25);
                            }

                            Ok(json!({
                                "width": rgb.width(),
                                "height": rgb.height(),
                                "jpeg_b64": B64.encode(&jpeg_bytes),
                            }))
                        })();
                        let _ = reply.send(res);
                    }
                    Ok(CamMsg::Stop) | Err(mpsc::RecvTimeoutError::Timeout) => {
                        if let Some(mut cam) = cam_opt.take() {
                            let _ = cam.stop_stream();
                            drop(cam);
                        }
                    }
                    Err(mpsc::RecvTimeoutError::Disconnected) => {
                        if let Some(mut cam) = cam_opt.take() {
                            let _ = cam.stop_stream();
                            drop(cam);
                        }
                        break;
                    }
                }
            }
        });
        tx
    })
}

#[cfg(target_os = "windows")]
fn capture_pc_webcam(quality: u8, max_width: u32) -> Result<Value, String> {
    let tx = webcam_sender();
    let (rtx, rrx) = std::sync::mpsc::sync_channel(1);
    tx.send(CamMsg::Capture(quality, max_width, rtx))
        .map_err(|_| "Thread caméra arrêté".to_string())?;
    rrx.recv().map_err(|_| "Pas de réponse webcam".to_string())?
}

#[cfg(target_os = "windows")]
fn stop_pc_webcam() -> Result<Value, String> {
    let _ = webcam_sender().try_send(CamMsg::Stop);
    Ok(json!({ "stopped": true }))
}

#[cfg(not(target_os = "windows"))]
fn stop_pc_webcam() -> Result<Value, String> {
    Ok(json!({ "stopped": true }))
}

#[cfg(not(target_os = "windows"))]
fn capture_pc_webcam(_quality: u8, _max_width: u32) -> Result<Value, String> {
    let out = Command::new("ffmpeg")
        .args([
            "-y",
            "-loglevel",
            "error",
            "-f",
            "v4l2",
            "-video_size",
            "640x480",
            "-i",
            "/dev/video0",
            "-frames:v",
            "1",
            "-f",
            "image2pipe",
            "-vcodec",
            "mjpeg",
            "-",
        ])
        .output()
        .map_err(|_| "Installez ffmpeg pour capturer la webcam Linux (/dev/video0)".to_string())?;
    if !out.status.success() || out.stdout.is_empty() {
        return Err("Webcam Linux (/dev/video0) introuvable ou occupée".to_string());
    }
    Ok(json!({
        "width": 640,
        "height": 480,
        "jpeg_b64": B64.encode(&out.stdout),
    }))
}
