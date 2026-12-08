use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};

use rusqlite::types::ValueRef;
use rusqlite::{Connection, OptionalExtension, params, params_from_iter};
use serde_json::{Map, Value};

use crate::account::permissions;
use crate::error::CoreError;
use crate::home::FridayHome;
use crate::log::Log;

const SCHEMA_SQL: &str = "\
PRAGMA journal_mode=WAL;
PRAGMA foreign_keys=ON;
CREATE TABLE IF NOT EXISTS snapshots(snapshot_id INTEGER PRIMARY KEY,content TEXT NOT NULL,\
app TEXT NOT NULL,window_title TEXT NOT NULL,url TEXT NOT NULL,domain TEXT NOT NULL,\
captured_at REAL NOT NULL,last_seen_at REAL NOT NULL,duration_s REAL NOT NULL DEFAULT 0,\
sighting_count INTEGER NOT NULL DEFAULT 1,fingerprint TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS snapshot_hash ON snapshots(fingerprint,last_seen_at DESC);
CREATE INDEX IF NOT EXISTS snapshots_seen ON snapshots(last_seen_at DESC);
CREATE VIRTUAL TABLE IF NOT EXISTS snapshots_fts USING fts5(content,app,window_title,url,domain,\
content='snapshots',content_rowid='snapshot_id');
CREATE TRIGGER IF NOT EXISTS snapshot_insert AFTER INSERT ON snapshots BEGIN \
INSERT INTO snapshots_fts(rowid,content,app,window_title,url,domain) \
VALUES(new.snapshot_id,new.content,new.app,new.window_title,new.url,new.domain); END;
CREATE TRIGGER IF NOT EXISTS snapshot_update AFTER UPDATE OF content ON snapshots BEGIN \
INSERT INTO snapshots_fts(snapshots_fts,rowid,content,app,window_title,url,domain) \
VALUES('delete',old.snapshot_id,old.content,old.app,old.window_title,old.url,old.domain); \
INSERT INTO snapshots_fts(rowid,content,app,window_title,url,domain) \
VALUES(new.snapshot_id,new.content,new.app,new.window_title,new.url,new.domain); END;
CREATE TABLE IF NOT EXISTS chronicle(level TEXT,period_key REAL,summary_text TEXT NOT NULL,\
snapshot_ids TEXT NOT NULL,is_dirty INTEGER NOT NULL DEFAULT 0,UNIQUE(level,period_key));
CREATE VIRTUAL TABLE IF NOT EXISTS chronicle_fts USING fts5(summary_text,content='chronicle');
CREATE TRIGGER IF NOT EXISTS chronicle_insert AFTER INSERT ON chronicle BEGIN \
INSERT INTO chronicle_fts(rowid,summary_text) VALUES(new.rowid,new.summary_text); END;
CREATE TRIGGER IF NOT EXISTS chronicle_update AFTER UPDATE OF summary_text ON chronicle BEGIN \
INSERT INTO chronicle_fts(chronicle_fts,rowid,summary_text) VALUES('delete',old.rowid,old.summary_text); \
INSERT INTO chronicle_fts(rowid,summary_text) VALUES(new.rowid,new.summary_text); END;";

#[derive(Debug, Clone)]
pub struct SnapshotRecord<'a> {
    pub app: &'a str,
    pub title: &'a str,
    pub url: &'a str,
    pub domain: &'a str,
    pub content: &'a str,
    pub focus_role: &'a str,
    pub focus_name: &'a str,
    pub fingerprint: &'a str,
    pub at: f64,
    pub since: Option<f64>,
    pub same_content: bool,
}

#[derive(Debug)]
pub struct ActivityStore {
    path: PathBuf,
    conn: Mutex<Connection>,
}

impl ActivityStore {
    pub fn open(home: &FridayHome) -> Result<Self, CoreError> {
        let path = home.join("activity.sqlite");
        if !path.exists() {
            fs::OpenOptions::new()
                .create_new(true)
                .write(true)
                .open(&path)
                .map_err(|source| CoreError::Io {
                    path: path.clone(),
                    source,
                })?;
            if let Err(err) = permissions::ensure_owner_only(&path) {
                Log::write(&format!(
                    "activity: could not restrict permissions on {}: {err}",
                    path.display()
                ));
            }
        }
        let conn = Connection::open(&path).map_err(|err| sql_err(&path, err))?;
        conn.execute_batch(SCHEMA_SQL)
            .map_err(|err| sql_err(&path, err))?;
        ensure_focus_columns(&conn, &path)?;
        Ok(Self {
            path,
            conn: Mutex::new(conn),
        })
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn record(&self, rec: &SnapshotRecord<'_>) -> bool {
        let now = rec.at;
        let elapsed = rec.since.map_or(0.0, |s| (now - s).max(0.0));
        let mut conn = self.conn.lock().unwrap_or_else(PoisonError::into_inner);
        let Ok(tx) = conn.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)
        else {
            Log::write("activity: failed to begin SQLite transaction");
            return false;
        };
        let existing_id: Option<i64> = tx
            .query_row(
                "SELECT snapshot_id FROM snapshots WHERE fingerprint=?1 AND last_seen_at BETWEEN ?2 AND ?3 \
                 ORDER BY last_seen_at DESC LIMIT 1",
                params![rec.fingerprint, now - 300.0, now],
                |row| row.get::<_, i64>(0),
            )
            .optional()
            .ok()
            .flatten();

        let write_ok = if let Some(id) = existing_id {
            let delta = if rec.same_content { elapsed } else { 0.0 };
            tx.execute(
                "UPDATE snapshots SET last_seen_at=?1, duration_s=duration_s+?2, sighting_count=sighting_count+1 \
                 WHERE snapshot_id=?3",
                params![now, delta, id],
            )
            .is_ok()
        } else if rec.since.is_some()
            && let Some(open_id) = tx
                .query_row(
                    "SELECT snapshot_id FROM snapshots WHERE app=?1 AND window_title=?2 AND url=?3 AND captured_at>=?4 \
                     ORDER BY last_seen_at DESC LIMIT 1",
                    params![rec.app, rec.title, rec.url, now - 300.0],
                    |row| row.get::<_, i64>(0),
                )
                .optional()
                .ok()
                .flatten()
        {
            tx.execute(
                "UPDATE snapshots SET content=?1, focused_role=?2, focused_name=?3, fingerprint=?4, \
                 last_seen_at=?5, sighting_count=sighting_count+1 WHERE snapshot_id=?6",
                params![
                    rec.content,
                    rec.focus_role,
                    rec.focus_name,
                    rec.fingerprint,
                    now,
                    open_id
                ],
            )
            .is_ok()
        } else {
            tx.execute(
                "INSERT INTO snapshots(content,app,window_title,url,domain,captured_at,last_seen_at,duration_s,\
                 fingerprint,focused_role,focused_name) VALUES(?1,?2,?3,?4,?5,?6,?7,0,?8,?9,?10)",
                params![
                    rec.content,
                    rec.app,
                    rec.title,
                    rec.url,
                    rec.domain,
                    now,
                    now,
                    rec.fingerprint,
                    rec.focus_role,
                    rec.focus_name
                ],
            )
            .is_ok()
        };
        if write_ok && tx.commit().is_ok() {
            true
        } else {
            Log::write("activity: failed to write snapshot row");
            false
        }
    }

    pub fn rows<P>(&self, sql: &str, values: P) -> Vec<Value>
    where
        P: IntoIterator,
        P::Item: rusqlite::ToSql,
    {
        let conn = self.conn.lock().unwrap_or_else(PoisonError::into_inner);
        let Ok(mut stmt) = conn.prepare(sql) else {
            return Vec::new();
        };
        let col_names: Vec<String> = stmt.column_names().map(str::to_owned).collect();
        let Ok(mut rows) = stmt.query(params_from_iter(values)) else {
            return Vec::new();
        };
        let mut out = Vec::new();
        while let Ok(Some(row)) = rows.next() {
            let mut obj = Map::new();
            for (idx, name) in col_names.iter().enumerate() {
                let Ok(cell) = row.get_ref(idx) else {
                    continue;
                };
                let val = match cell {
                    ValueRef::Integer(n) => Value::from(n),
                    ValueRef::Real(f) => Value::from(f),
                    ValueRef::Text(bytes) => {
                        Value::String(String::from_utf8_lossy(bytes).into_owned())
                    }
                    ValueRef::Null | ValueRef::Blob(_) => continue,
                };
                obj.insert(name.clone(), val);
            }
            out.push(Value::Object(obj));
        }
        out
    }

    pub fn write<P>(&self, sql: &str, values: P) -> bool
    where
        P: IntoIterator,
        P::Item: rusqlite::ToSql,
    {
        let conn = self.conn.lock().unwrap_or_else(PoisonError::into_inner);
        conn.execute(sql, params_from_iter(values)).is_ok()
    }
}

fn ensure_focus_columns(conn: &Connection, path: &Path) -> Result<(), CoreError> {
    let mut existing = Vec::new();
    {
        let mut stmt = conn
            .prepare("PRAGMA table_info(snapshots)")
            .map_err(|err| sql_err(path, err))?;
        let mut rows = stmt.query([]).map_err(|err| sql_err(path, err))?;
        while let Ok(Some(row)) = rows.next() {
            if let Ok(name) = row.get::<_, String>(1) {
                existing.push(name);
            }
        }
    }
    for col in ["focused_role", "focused_name"] {
        if !existing.iter().any(|c| c == col) {
            let sql = format!("ALTER TABLE snapshots ADD COLUMN {col} TEXT NOT NULL DEFAULT ''");
            conn.execute_batch(&sql).map_err(|err| sql_err(path, err))?;
        }
    }
    Ok(())
}

fn sql_err(path: &Path, err: rusqlite::Error) -> CoreError {
    CoreError::Io {
        path: path.to_path_buf(),
        source: std::io::Error::other(err),
    }
}
