use serde::Deserialize;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::UNIX_EPOCH;
use sysinfo::{Disks, System};

#[derive(Deserialize)]
struct RpcCommand {
    cmd: String,
    #[serde(default)]
    path: Option<String>,
    #[serde(default)]
    text: Option<String>,
    #[serde(default)]
    action: Option<String>,
}

/// Executes a Phase 2 RPC command (File Explorer, System Telemetry, Clipboard, Power)
/// and returns a JSON response string. Never panics.
pub fn handle_rpc(raw_json: &str) -> String {
    let req: RpcCommand = match serde_json::from_str(raw_json) {
        Ok(r) => r,
        Err(e) => return json!({ "ok": false, "error": format!("Requête invalide: {e}") }).to_string(),
    };

    let result: Result<Value, String> = match req.cmd.as_str() {
        "sys.info" => Ok(get_system_info()),
        "sys.power" => handle_power(req.action.as_deref().unwrap_or("")),
        "clipboard.get" => get_clipboard().map(|t| json!({ "text": t })),
        "clipboard.set" => set_clipboard(req.text.as_deref().unwrap_or("")).map(|_| json!({})),
        "fs.roots" => Ok(get_fs_roots()),
        "fs.list" => list_dir(req.path.as_deref().unwrap_or("")),
        "fs.stat" => stat_path(req.path.as_deref().unwrap_or("")),
        "fs.mkdir" => make_dir(req.path.as_deref().unwrap_or("")),
        "fs.delete" => delete_path(req.path.as_deref().unwrap_or("")),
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
        let out = Command::new("powershell")
            .args(["-NoProfile", "-Command", "Get-Clipboard -Raw"])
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
        let mut child = Command::new("clip.exe")
            .stdin(Stdio::piped())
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
