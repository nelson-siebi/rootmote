use anyhow::Result;
use rusqlite::{params, Connection};
use serde::Serialize;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize)]
pub struct UserRecord {
    pub id: String,
    pub email: String,
    pub display_name: String,
    #[serde(skip_serializing)]
    pub password_hash: String,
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
        // WAL mode + low cache footprint for 2 GB RAM VPS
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
                 created_at INTEGER NOT NULL
             );

             CREATE TABLE IF NOT EXISTS devices (
                 id TEXT PRIMARY KEY,
                 user_id TEXT NOT NULL,
                 name TEXT NOT NULL,
                 os TEXT NOT NULL,
                 last_seen INTEGER NOT NULL,
                 FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
             );",
        )?;
        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
        })
    }

    pub fn create_user(&self, email: &str, display_name: &str, password_hash: &str) -> Result<UserRecord> {
        let id = uuid::Uuid::new_v4().to_string();
        let now = unix_now();
        let email_norm = email.trim().to_lowercase();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO users (id, email, display_name, password_hash, created_at) VALUES (?1, ?2, ?3, ?4, ?5)",
            params![id, email_norm, display_name.trim(), password_hash, now],
        )?;
        Ok(UserRecord {
            id,
            email: email_norm,
            display_name: display_name.trim().to_string(),
            password_hash: password_hash.to_string(),
            created_at: now,
        })
    }

    pub fn find_user_by_email(&self, email: &str) -> Result<Option<UserRecord>> {
        let email_norm = email.trim().to_lowercase();
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, email, display_name, password_hash, created_at FROM users WHERE email = ?1",
        )?;
        let mut rows = stmt.query(params![email_norm])?;
        if let Some(row) = rows.next()? {
            Ok(Some(UserRecord {
                id: row.get(0)?,
                email: row.get(1)?,
                display_name: row.get(2)?,
                password_hash: row.get(3)?,
                created_at: row.get(4)?,
            }))
        } else {
            Ok(None)
        }
    }

    pub fn find_user_by_id(&self, user_id: &str) -> Result<Option<UserRecord>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, email, display_name, password_hash, created_at FROM users WHERE id = ?1",
        )?;
        let mut rows = stmt.query(params![user_id])?;
        if let Some(row) = rows.next()? {
            Ok(Some(UserRecord {
                id: row.get(0)?,
                email: row.get(1)?,
                display_name: row.get(2)?,
                password_hash: row.get(3)?,
                created_at: row.get(4)?,
            }))
        } else {
            Ok(None)
        }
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
    fn user_and_device_lifecycle() {
        let db = Database::open(":memory:").unwrap();
        let u = db.create_user("test@rootmote.dev", "Nelson", "hash123").unwrap();
        let fetched = db.find_user_by_email("TEST@rootmote.dev").unwrap().unwrap();
        assert_eq!(u.id, fetched.id);

        db.upsert_device("pc-1", &u.id, "NELSIUS", "windows").unwrap();
        let devs = db.list_devices(&u.id).unwrap();
        assert_eq!(devs.len(), 1);
        assert_eq!(devs[0].name, "NELSIUS");

        assert!(db.delete_device(&u.id, "pc-1").unwrap());
        assert!(db.list_devices(&u.id).unwrap().is_empty());
    }
}
