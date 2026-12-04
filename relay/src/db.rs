use anyhow::Result;
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize)]
pub struct UserRecord {
    pub id: String,
    pub email: String,
    pub display_name: String,
    #[serde(skip_serializing)]
    pub password_hash: String,
    pub role: String,
    pub plan: String,
    pub plan_expires_at: i64,
    pub banned: bool,
    pub suspended_until: i64,
    pub created_at: i64,
}

impl UserRecord {
    pub fn is_pro_active(&self) -> bool {
        self.plan == "pro" && (self.plan_expires_at == 0 || self.plan_expires_at > unix_now())
    }

    pub fn is_suspended(&self) -> bool {
        self.suspended_until > unix_now()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AdCampaign {
    pub id: String,
    pub title: String,
    pub subtitle: String,
    pub cta_label: String,
    pub target_url: String,
    pub image_url: String,
    pub placement: String, // "banner" | "card" | "interstitial"
    pub accent_color: String,
    pub active: bool,
    pub impressions: i64,
    pub clicks: i64,
    pub created_at: i64,
}

#[derive(Debug, Clone, Serialize)]
pub struct DeviceRecord {
    pub id: String,
    pub user_id: String,
    pub name: String,
    pub os: String,
    pub last_seen: i64,
    pub online: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PricingPlan {
    pub id: String,
    pub name: String,
    pub price_xof: i64,
    pub duration_days: i64,
    pub description: String,
    pub priority: bool,
    pub no_ads: bool,
    pub active: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PromoCode {
    pub code: String,
    pub discount_type: String, // "percent" | "fixed"
    pub value: i64,
    pub max_uses: i64,
    pub used_count: i64,
    pub expires_at: i64,
    pub active: bool,
}

#[derive(Debug, Clone, Serialize)]
pub struct PaymentRecord {
    pub id: String,
    pub tx_ref: String,
    pub user_id: String,
    pub user_email: String,
    pub plan_id: String,
    pub amount_xof: i64,
    pub promo_code: Option<String>,
    pub status: String, // "pending" | "paid" | "failed"
    pub created_at: i64,
}

#[derive(Debug, Clone, Serialize)]
pub struct EmailLog {
    pub id: i64,
    pub recipient: String,
    pub subject: String,
    pub status: String,
    pub created_at: i64,
}

#[derive(Clone)]
pub struct Database {
    conn: Arc<Mutex<Connection>>,
}

impl Database {
    pub fn open(path: &str) -> Result<Self> {
        let conn = if path == ":memory:" {
            Connection::open_in_memory()?
        } else {
            Connection::open(path)?
        };
        conn.execute_batch(
            "PRAGMA journal_mode = WAL;
             PRAGMA synchronous = NORMAL;
             PRAGMA cache_size = -2000;
             PRAGMA foreign_keys = ON;

             CREATE TABLE IF NOT EXISTS users (
                 id TEXT PRIMARY KEY,
                 email TEXT UNIQUE NOT NULL,
                 display_name TEXT NOT NULL,
                 password_hash TEXT NOT NULL,
                 role TEXT NOT NULL DEFAULT 'user',
                 plan TEXT NOT NULL DEFAULT 'free',
                 plan_expires_at INTEGER NOT NULL DEFAULT 0,
                 banned INTEGER NOT NULL DEFAULT 0,
                 created_at INTEGER NOT NULL
             );

             CREATE TABLE IF NOT EXISTS devices (
                 id TEXT PRIMARY KEY,
                 user_id TEXT NOT NULL,
                 name TEXT NOT NULL,
                 os TEXT NOT NULL,
                 last_seen INTEGER NOT NULL,
                 FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
             );

             CREATE TABLE IF NOT EXISTS pricing_plans (
                 id TEXT PRIMARY KEY,
                 name TEXT NOT NULL,
                 price_xof INTEGER NOT NULL,
                 duration_days INTEGER NOT NULL,
                 description TEXT NOT NULL,
                 priority INTEGER NOT NULL DEFAULT 0,
                 no_ads INTEGER NOT NULL DEFAULT 0,
                 active INTEGER NOT NULL DEFAULT 1
             );

             CREATE TABLE IF NOT EXISTS promo_codes (
                 code TEXT PRIMARY KEY,
                 discount_type TEXT NOT NULL,
                 value INTEGER NOT NULL,
                 max_uses INTEGER NOT NULL DEFAULT 0,
                 used_count INTEGER NOT NULL DEFAULT 0,
                 expires_at INTEGER NOT NULL DEFAULT 0,
                 active INTEGER NOT NULL DEFAULT 1
             );

             CREATE TABLE IF NOT EXISTS payments (
                 id TEXT PRIMARY KEY,
                 tx_ref TEXT UNIQUE NOT NULL,
                 user_id TEXT NOT NULL,
                 plan_id TEXT NOT NULL,
                 amount_xof INTEGER NOT NULL,
                 promo_code TEXT,
                 status TEXT NOT NULL DEFAULT 'pending',
                 created_at INTEGER NOT NULL
             );

             CREATE TABLE IF NOT EXISTS app_settings (
                 key TEXT PRIMARY KEY,
                 value TEXT NOT NULL
             );

             CREATE TABLE IF NOT EXISTS email_logs (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 recipient TEXT NOT NULL,
                 subject TEXT NOT NULL,
                 status TEXT NOT NULL,
                 created_at INTEGER NOT NULL
             );

             CREATE TABLE IF NOT EXISTS ads (
                 id TEXT PRIMARY KEY,
                 title TEXT NOT NULL,
                 subtitle TEXT NOT NULL,
                 cta_label TEXT NOT NULL DEFAULT 'Découvrir',
                 target_url TEXT NOT NULL,
                 image_url TEXT NOT NULL DEFAULT '',
                 placement TEXT NOT NULL DEFAULT 'banner',
                 accent_color TEXT NOT NULL DEFAULT '#00E599',
                 active INTEGER NOT NULL DEFAULT 1,
                 impressions INTEGER NOT NULL DEFAULT 0,
                 clicks INTEGER NOT NULL DEFAULT 0,
                 created_at INTEGER NOT NULL
             );",
        )?;

        // Safe migration for existing databases
        let _ = conn.execute(
            "ALTER TABLE users ADD COLUMN suspended_until INTEGER NOT NULL DEFAULT 0",
            [],
        );
        let _ = conn.execute(
            "ALTER TABLE users ADD COLUMN email_verified INTEGER NOT NULL DEFAULT 1",
            [],
        );
        let _ = conn.execute(
            "CREATE TABLE IF NOT EXISTS auth_codes (
                 email TEXT NOT NULL,
                 purpose TEXT NOT NULL,
                 code TEXT NOT NULL,
                 expires_at INTEGER NOT NULL,
                 PRIMARY KEY(email, purpose)
             )",
            [],
        );

        let ad_count: i64 = conn.query_row("SELECT COUNT(*) FROM ads", [], |r| r.get(0))?;
        if ad_count == 0 {
            let now = unix_now();
            conn.execute(
                "INSERT INTO ads (id, title, subtitle, cta_label, target_url, image_url, placement, accent_color, active, impressions, clicks, created_at)
                 VALUES
                 ('ad_pro_upgrade', 'Passez à RootMote Pro — Zéro pub', 'Connexion Cloud prioritaire, transfert illimité & 4 manettes sans interruption.', 'Activer Pro', '/account', '', 'banner', '#00E599', 1, 0, 0, ?1),
                 ('ad_nelsius_studio', 'Propulsé par Nelsius Studio Ltd', 'Découvrez nos solutions cloud, paiement Nelsius Pay & outils open-source.', 'Visiter', 'https://github.com/nelson-siebi/rootmote', '', 'card', '#38BDF8', 1, 0, 0, ?1)",
                params![now],
            )?;
        }

        // Seed default commercial plans (admin can edit prices anytime)
        let plan_count: i64 =
            conn.query_row("SELECT COUNT(*) FROM pricing_plans", [], |r| r.get(0))?;
        if plan_count == 0 {
            conn.execute(
                "INSERT INTO pricing_plans (id, name, price_xof, duration_days, description, priority, no_ads, active)
                 VALUES
                 ('free', 'Gratuit', 0, 0, 'Wi-Fi, USB, Bluetooth, 1-4 joueurs local, publicites discretes.', 0, 0, 1),
                 ('pro_monthly', 'Pro Mensuel', 2000, 30, 'Sans publicite, connexion Internet prioritaire, transfert & ecran HD.', 1, 1, 1),
                 ('pro_yearly', 'Pro Annuel', 18000, 365, 'Tous les avantages Pro avec 25% de reduction annuelle.', 1, 1, 1)",
                [],
            )?;
        }

        // Seed default settings (Nelsius Pay, Notideus Email, Branding, Ads — 100% admin-configurable)
        let defaults = [
            ("site_name", "RootMote"),
            ("logo_url", ""),
            ("contact_email", "contact@rootmote.app"),
            ("github_url", "https://github.com/nelson-siebi/rootmote"),
            ("nelsius_api_url", "https://api.nelsiuspay.com/v1"),
            ("nelsius_api_key", ""),
            ("nelsius_pay_secret", ""),
            ("nelsius_webhook_secret", ""),
            ("notideus_api_url", "https://api.notideus.com/v1"),
            ("notideus_api_key", ""),
            ("notideus_from_email", "no-reply@rootmote.app"),
            ("notideus_sender_name", "RootMote by Nelsius Studio"),
            ("ads_enabled", "true"),
            ("ads_frequency_sec", "180"),
            ("ads_banner_text", "Passez a RootMote Pro (2 000 FCFA/mois) : zero pub & priorite Internet."),
            ("admob_app_id", ""),
            ("admob_banner_id", ""),
            ("admob_interstitial_id", ""),
            ("google_oauth_client_id", ""),
            ("github_oauth_client_id", ""),
            ("seo_description", "RootMote — Contrôlez votre PC depuis votre téléphone via Wi-Fi, USB, Bluetooth ou Internet. Open-source par Nelsius Studio Ltd."),
            ("seo_keywords", "RootMote, remote desktop, gamepad, manette PC, webcam mobile, Nelsius Studio"),
            ("max_tunnels", "100"),
            ("maintenance_mode", "false"),
            ("app_version", "0.2.0"),
            ("download_windows_url", "https://github.com/nelson-siebi/rootmote/releases/latest/download/RootMote-Setup.exe"),
            ("download_android_url", "https://github.com/nelson-siebi/rootmote/releases/latest/download/rootmote-android.apk"),
            ("download_linux_url", "https://github.com/nelson-siebi/rootmote/releases/latest/download/rootmote-server-linux"),
            ("download_relay_url", "https://github.com/nelson-siebi/rootmote/releases/latest/download/rootmote-relay-linux"),
        ];
        for (k, v) in defaults {
            conn.execute(
                "INSERT OR IGNORE INTO app_settings (key, value) VALUES (?1, ?2)",
                params![k, v],
            )?;
        }

        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
        })
    }

    pub fn create_user(
        &self,
        email: &str,
        display_name: &str,
        password_hash: &str,
        force_admin: bool,
    ) -> Result<UserRecord> {
        let id = uuid::Uuid::new_v4().to_string();
        let now = unix_now();
        let email_norm = email.trim().to_lowercase();
        let conn = self.conn.lock().unwrap();
        let existing_count: i64 =
            conn.query_row("SELECT COUNT(*) FROM users", [], |r| r.get(0))?;
        // First registered user automatically becomes Admin
        let role = if force_admin || existing_count == 0 {
            "admin"
        } else {
            "user"
        };

        let verified_flag = if role == "admin" { 1 } else { 0 };
        conn.execute(
            "INSERT INTO users (id, email, display_name, password_hash, role, plan, plan_expires_at, banned, email_verified, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, 'free', 0, 0, ?6, ?7)",
            params![id, email_norm, display_name.trim(), password_hash, role, verified_flag, now],
        )?;
        Ok(UserRecord {
            id,
            email: email_norm,
            display_name: display_name.trim().to_string(),
            password_hash: password_hash.to_string(),
            role: role.to_string(),
            plan: "free".to_string(),
            plan_expires_at: 0,
            banned: false,
            suspended_until: 0,
            created_at: now,
        })
    }

    fn map_user(row: &rusqlite::Row<'_>) -> rusqlite::Result<UserRecord> {
        Ok(UserRecord {
            id: row.get(0)?,
            email: row.get(1)?,
            display_name: row.get(2)?,
            password_hash: row.get(3)?,
            role: row.get(4)?,
            plan: row.get(5)?,
            plan_expires_at: row.get(6)?,
            banned: row.get::<_, i64>(7)? != 0,
            suspended_until: row.get(8)?,
            created_at: row.get(9)?,
        })
    }

    pub fn find_user_by_email(&self, email: &str) -> Result<Option<UserRecord>> {
        let email_norm = email.trim().to_lowercase();
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, email, display_name, password_hash, role, plan, plan_expires_at, banned, suspended_until, created_at
             FROM users WHERE email = ?1",
        )?;
        let mut rows = stmt.query(params![email_norm])?;
        if let Some(row) = rows.next()? {
            Ok(Some(Self::map_user(row)?))
        } else {
            Ok(None)
        }
    }

    pub fn find_user_by_id(&self, user_id: &str) -> Result<Option<UserRecord>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, email, display_name, password_hash, role, plan, plan_expires_at, banned, suspended_until, created_at
             FROM users WHERE id = ?1",
        )?;
        let mut rows = stmt.query(params![user_id])?;
        if let Some(row) = rows.next()? {
            Ok(Some(Self::map_user(row)?))
        } else {
            Ok(None)
        }
    }

    pub fn list_all_users(&self) -> Result<Vec<UserRecord>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, email, display_name, password_hash, role, plan, plan_expires_at, banned, suspended_until, created_at
             FROM users ORDER BY created_at DESC",
        )?;
        let rows = stmt.query_map([], Self::map_user)?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn update_user_admin(
        &self,
        user_id: &str,
        plan: Option<&str>,
        plan_expires_at: Option<i64>,
        role: Option<&str>,
        banned: Option<bool>,
        suspended_until: Option<i64>,
    ) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        if let Some(p) = plan {
            conn.execute("UPDATE users SET plan = ?1 WHERE id = ?2", params![p, user_id])?;
        }
        if let Some(exp) = plan_expires_at {
            conn.execute(
                "UPDATE users SET plan_expires_at = ?1 WHERE id = ?2",
                params![exp, user_id],
            )?;
        }
        if let Some(r) = role {
            conn.execute("UPDATE users SET role = ?1 WHERE id = ?2", params![r, user_id])?;
        }
        if let Some(b) = banned {
            conn.execute(
                "UPDATE users SET banned = ?1 WHERE id = ?2",
                params![if b { 1 } else { 0 }, user_id],
            )?;
        }
        if let Some(sus) = suspended_until {
            conn.execute(
                "UPDATE users SET suspended_until = ?1 WHERE id = ?2",
                params![sus, user_id],
            )?;
        }
        Ok(())
    }

    pub fn delete_user(&self, user_id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM users WHERE id = ?1", params![user_id])?;
        Ok(())
    }

    pub fn upsert_device(&self, device_id: &str, user_id: &str, name: &str, os: &str) -> Result<()> {
        let now = unix_now();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO devices (id, user_id, name, os, last_seen) VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(id) DO UPDATE SET name = excluded.name, os = excluded.os, last_seen = excluded.last_seen
             WHERE devices.user_id = excluded.user_id",
            params![device_id, user_id, name, os, now],
        )?;
        Ok(())
    }

    pub fn list_devices(&self, user_id: &str) -> Result<Vec<DeviceRecord>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, user_id, name, os, last_seen FROM devices WHERE user_id = ?1 ORDER BY last_seen DESC",
        )?;
        let rows = stmt.query_map(params![user_id], |row| {
            Ok(DeviceRecord {
                id: row.get(0)?,
                user_id: row.get(1)?,
                name: row.get(2)?,
                os: row.get(3)?,
                last_seen: row.get(4)?,
                online: false,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn delete_device(&self, user_id: &str, device_id: &str) -> Result<bool> {
        let conn = self.conn.lock().unwrap();
        let affected = conn.execute(
            "DELETE FROM devices WHERE id = ?1 AND user_id = ?2",
            params![device_id, user_id],
        )?;
        Ok(affected > 0)
    }

    pub fn list_plans(&self) -> Result<Vec<PricingPlan>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, name, price_xof, duration_days, description, priority, no_ads, active
             FROM pricing_plans ORDER BY price_xof ASC",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok(PricingPlan {
                id: r.get(0)?,
                name: r.get(1)?,
                price_xof: r.get(2)?,
                duration_days: r.get(3)?,
                description: r.get(4)?,
                priority: r.get::<_, i64>(5)? != 0,
                no_ads: r.get::<_, i64>(6)? != 0,
                active: r.get::<_, i64>(7)? != 0,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn upsert_plan(&self, plan: &PricingPlan) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO pricing_plans (id, name, price_xof, duration_days, description, priority, no_ads, active)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
             ON CONFLICT(id) DO UPDATE SET
               name = excluded.name,
               price_xof = excluded.price_xof,
               duration_days = excluded.duration_days,
               description = excluded.description,
               priority = excluded.priority,
               no_ads = excluded.no_ads,
               active = excluded.active",
            params![
                plan.id,
                plan.name,
                plan.price_xof,
                plan.duration_days,
                plan.description,
                if plan.priority { 1 } else { 0 },
                if plan.no_ads { 1 } else { 0 },
                if plan.active { 1 } else { 0 },
            ],
        )?;
        Ok(())
    }

    pub fn list_promos(&self) -> Result<Vec<PromoCode>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT code, discount_type, value, max_uses, used_count, expires_at, active
             FROM promo_codes ORDER BY code ASC",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok(PromoCode {
                code: r.get(0)?,
                discount_type: r.get(1)?,
                value: r.get(2)?,
                max_uses: r.get(3)?,
                used_count: r.get(4)?,
                expires_at: r.get(5)?,
                active: r.get::<_, i64>(6)? != 0,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn upsert_promo(&self, promo: &PromoCode) -> Result<()> {
        let code = promo.code.trim().to_uppercase();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO promo_codes (code, discount_type, value, max_uses, used_count, expires_at, active)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
             ON CONFLICT(code) DO UPDATE SET
               discount_type = excluded.discount_type,
               value = excluded.value,
               max_uses = excluded.max_uses,
               expires_at = excluded.expires_at,
               active = excluded.active",
            params![
                code,
                promo.discount_type,
                promo.value,
                promo.max_uses,
                promo.used_count,
                promo.expires_at,
                if promo.active { 1 } else { 0 },
            ],
        )?;
        Ok(())
    }

    pub fn find_valid_promo(&self, code: &str) -> Result<Option<PromoCode>> {
        let upper = code.trim().to_uppercase();
        let now = unix_now();
        let promos = self.list_promos()?;
        Ok(promos.into_iter().find(|p| {
            p.code == upper
                && p.active
                && (p.max_uses == 0 || p.used_count < p.max_uses)
                && (p.expires_at == 0 || p.expires_at > now)
        }))
    }

    pub fn create_payment(
        &self,
        user_id: &str,
        plan_id: &str,
        amount_xof: i64,
        promo_code: Option<&str>,
    ) -> Result<(String, String)> {
        let id = uuid::Uuid::new_v4().to_string();
        let tx_ref = format!("RM-{}", &id[..12].to_uppercase());
        let now = unix_now();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO payments (id, tx_ref, user_id, plan_id, amount_xof, promo_code, status, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, 'pending', ?7)",
            params![id, tx_ref, user_id, plan_id, amount_xof, promo_code, now],
        )?;
        Ok((id, tx_ref))
    }

    pub fn confirm_payment(&self, tx_ref: &str) -> Result<Option<(String, String)>> {
        let conn = self.conn.lock().unwrap();
        let row: Option<(String, String, Option<String>)> = conn
            .query_row(
                "SELECT user_id, plan_id, promo_code FROM payments WHERE tx_ref = ?1 AND status != 'paid'",
                params![tx_ref],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .ok();

        let Some((user_id, plan_id, promo)) = row else {
            return Ok(None);
        };

        let duration_days: i64 = conn
            .query_row(
                "SELECT duration_days FROM pricing_plans WHERE id = ?1",
                params![plan_id],
                |r| r.get(0),
            )
            .unwrap_or(30);

        let new_expiry = unix_now() + duration_days * 86_400;
        conn.execute(
            "UPDATE payments SET status = 'paid' WHERE tx_ref = ?1",
            params![tx_ref],
        )?;
        conn.execute(
            "UPDATE users SET plan = 'pro', plan_expires_at = ?1 WHERE id = ?2",
            params![new_expiry, user_id],
        )?;
        if let Some(code) = promo {
            let _ = conn.execute(
                "UPDATE promo_codes SET used_count = used_count + 1 WHERE code = ?1",
                params![code],
            );
        }
        Ok(Some((user_id, plan_id)))
    }

    pub fn list_payments(&self) -> Result<Vec<PaymentRecord>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT p.id, p.tx_ref, p.user_id, COALESCE(u.email, ''), p.plan_id, p.amount_xof, p.promo_code, p.status, p.created_at
             FROM payments p LEFT JOIN users u ON u.id = p.user_id
             ORDER BY p.created_at DESC LIMIT 100",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok(PaymentRecord {
                id: r.get(0)?,
                tx_ref: r.get(1)?,
                user_id: r.get(2)?,
                user_email: r.get(3)?,
                plan_id: r.get(4)?,
                amount_xof: r.get(5)?,
                promo_code: r.get(6)?,
                status: r.get(7)?,
                created_at: r.get(8)?,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn get_settings(&self) -> Result<HashMap<String, String>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare("SELECT key, value FROM app_settings")?;
        let rows = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?;
        let mut map = HashMap::new();
        for r in rows {
            let (k, v) = r?;
            map.insert(k, v);
        }
        Ok(map)
    }

    pub fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO app_settings (key, value) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            params![key, value],
        )?;
        Ok(())
    }

    pub fn log_email(&self, recipient: &str, subject: &str, status: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO email_logs (recipient, subject, status, created_at) VALUES (?1, ?2, ?3, ?4)",
            params![recipient, subject, status, unix_now()],
        )?;
        Ok(())
    }

    pub fn list_email_logs(&self) -> Result<Vec<EmailLog>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, recipient, subject, status, created_at FROM email_logs ORDER BY id DESC LIMIT 50",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok(EmailLog {
                id: r.get(0)?,
                recipient: r.get(1)?,
                subject: r.get(2)?,
                status: r.get(3)?,
                created_at: r.get(4)?,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn list_ads(&self, only_active: bool) -> Result<Vec<AdCampaign>> {
        let conn = self.conn.lock().unwrap();
        let sql = if only_active {
            "SELECT id, title, subtitle, cta_label, target_url, image_url, placement, accent_color, active, impressions, clicks, created_at FROM ads WHERE active = 1 ORDER BY created_at DESC"
        } else {
            "SELECT id, title, subtitle, cta_label, target_url, image_url, placement, accent_color, active, impressions, clicks, created_at FROM ads ORDER BY created_at DESC"
        };
        let mut stmt = conn.prepare(sql)?;
        let rows = stmt.query_map([], |r| {
            Ok(AdCampaign {
                id: r.get(0)?,
                title: r.get(1)?,
                subtitle: r.get(2)?,
                cta_label: r.get(3)?,
                target_url: r.get(4)?,
                image_url: r.get(5)?,
                placement: r.get(6)?,
                accent_color: r.get(7)?,
                active: r.get::<_, i64>(8)? != 0,
                impressions: r.get(9)?,
                clicks: r.get(10)?,
                created_at: r.get(11)?,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn upsert_ad(&self, ad: &AdCampaign) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        let id = if ad.id.trim().is_empty() {
            uuid::Uuid::new_v4().to_string()
        } else {
            ad.id.clone()
        };
        let created = if ad.created_at == 0 {
            unix_now()
        } else {
            ad.created_at
        };
        conn.execute(
            "INSERT INTO ads (id, title, subtitle, cta_label, target_url, image_url, placement, accent_color, active, impressions, clicks, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, 0, 0, ?10)
             ON CONFLICT(id) DO UPDATE SET
               title = excluded.title,
               subtitle = excluded.subtitle,
               cta_label = excluded.cta_label,
               target_url = excluded.target_url,
               image_url = excluded.image_url,
               placement = excluded.placement,
               accent_color = excluded.accent_color,
               active = excluded.active",
            params![
                id,
                ad.title,
                ad.subtitle,
                ad.cta_label,
                ad.target_url,
                ad.image_url,
                ad.placement,
                ad.accent_color,
                if ad.active { 1 } else { 0 },
                created
            ],
        )?;
        Ok(())
    }

    pub fn delete_ad(&self, id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM ads WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn set_auth_code(&self, email: &str, purpose: &str, code: &str, ttl_secs: i64) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        let email_norm = email.trim().to_lowercase();
        let exp = unix_now() + ttl_secs;
        conn.execute(
            "INSERT INTO auth_codes (email, purpose, code, expires_at) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT(email, purpose) DO UPDATE SET code = excluded.code, expires_at = excluded.expires_at",
            params![email_norm, purpose, code.trim(), exp],
        )?;
        Ok(())
    }

    pub fn verify_auth_code(&self, email: &str, purpose: &str, code: &str) -> Result<bool> {
        let conn = self.conn.lock().unwrap();
        let email_norm = email.trim().to_lowercase();
        let mut stmt = conn.prepare(
            "SELECT code, expires_at FROM auth_codes WHERE email = ?1 AND purpose = ?2",
        )?;
        let mut rows = stmt.query(params![email_norm, purpose])?;
        if let Some(row) = rows.next()? {
            let expected: String = row.get(0)?;
            let exp: i64 = row.get(1)?;
            if expected == code.trim() && exp > unix_now() {
                drop(rows);
                drop(stmt);
                let _ = conn.execute(
                    "DELETE FROM auth_codes WHERE email = ?1 AND purpose = ?2",
                    params![email_norm, purpose],
                );
                return Ok(true);
            }
        }
        Ok(false)
    }

    pub fn is_email_verified(&self, email: &str) -> bool {
        let conn = self.conn.lock().unwrap();
        let email_norm = email.trim().to_lowercase();
        conn.query_row(
            "SELECT email_verified FROM users WHERE email = ?1",
            params![email_norm],
            |r| r.get::<_, i64>(0),
        )
        .map(|v| v != 0)
        .unwrap_or(true)
    }

    pub fn mark_email_verified(&self, email: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE users SET email_verified = 1 WHERE email = ?1",
            params![email.trim().to_lowercase()],
        )?;
        Ok(())
    }

    pub fn update_password(&self, email: &str, new_hash: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE users SET password_hash = ?1, email_verified = 1 WHERE email = ?2",
            params![new_hash, email.trim().to_lowercase()],
        )?;
        Ok(())
    }

    pub fn update_user_profile(&self, user_id: &str, display_name: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE users SET display_name = ?1 WHERE id = ?2",
            params![display_name.trim(), user_id],
        )?;
        Ok(())
    }

    pub fn list_user_payments(&self, user_id: &str) -> Result<Vec<PaymentRecord>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT p.id, p.tx_ref, p.user_id, COALESCE(u.email, ''), p.plan_id, p.amount_xof, p.promo_code, p.status, p.created_at
             FROM payments p LEFT JOIN users u ON p.user_id = u.id
             WHERE p.user_id = ?1 ORDER BY p.created_at DESC LIMIT 50",
        )?;
        let rows = stmt.query_map(params![user_id], |r| {
            Ok(PaymentRecord {
                id: r.get(0)?,
                tx_ref: r.get(1)?,
                user_id: r.get(2)?,
                user_email: r.get(3)?,
                plan_id: r.get(4)?,
                amount_xof: r.get(5)?,
                promo_code: r.get(6)?,
                status: r.get(7)?,
                created_at: r.get(8)?,
            })
        })?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }

    pub fn track_ad_event(&self, id: &str, event: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        if event == "click" {
            conn.execute("UPDATE ads SET clicks = clicks + 1 WHERE id = ?1", params![id])?;
        } else {
            conn.execute(
                "UPDATE ads SET impressions = impressions + 1 WHERE id = ?1",
                params![id],
            )?;
        }
        Ok(())
    }
}

pub fn unix_now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn commercial_billing_and_promo_flow() {
        let db = Database::open(":memory:").unwrap();
        let admin = db.create_user("admin@rootmote.app", "Admin", "h1", false).unwrap();
        assert_eq!(admin.role, "admin");

        let user = db.create_user("client@rootmote.app", "Client", "h2", false).unwrap();
        assert_eq!(user.role, "user");
        assert!(!user.is_pro_active());

        db.upsert_promo(&PromoCode {
            code: "LAUNCH25".into(),
            discount_type: "percent".into(),
            value: 25,
            max_uses: 100,
            used_count: 0,
            expires_at: 0,
            active: true,
        })
        .unwrap();

        let promo = db.find_valid_promo("launch25").unwrap().unwrap();
        assert_eq!(promo.value, 25);

        let (_, tx_ref) = db
            .create_payment(&user.id, "pro_monthly", 1500, Some("LAUNCH25"))
            .unwrap();
        let confirmed = db.confirm_payment(&tx_ref).unwrap();
        assert!(confirmed.is_some());

        let updated = db.find_user_by_id(&user.id).unwrap().unwrap();
        assert!(updated.is_pro_active());
    }
}
