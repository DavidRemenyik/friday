use std::collections::HashSet;
use std::fs;
use std::path::Path;

use rusqlite::{Connection, OpenFlags};

use crate::memory::format::{CORE_LIMIT, now_seconds, take_chars};
use crate::memory::io::write_atomic;

pub(super) struct LegacyMigration {
    pub(super) migrated: bool,
    pub(super) notes: Vec<LegacyNote>,
    pub(super) sessions: Vec<(f64, String)>,
}

pub(super) struct LegacyNote {
    pub(super) kind: String,
    pub(super) text: String,
    pub(super) created: f64,
}

pub(super) fn read_legacy(home: &Path, core_dest: &Path) -> LegacyMigration {
    let old_core = fs::read_to_string(home.join("core.md")).unwrap_or_default();
    let old_profile = fs::read_to_string(home.join("profile.md")).unwrap_or_default();
    let mut migrated = false;

    let mut merged_lines = Vec::new();
    let mut seen_lines = HashSet::new();
    for block in [&old_profile, &old_core] {
        for raw in block.lines() {
            let trimmed = raw.trim();
            if trimmed.is_empty() {
                continue;
            }
            if seen_lines.insert(trimmed.to_lowercase()) {
                merged_lines.push(trimmed.to_owned());
            }
        }
    }
    if !merged_lines.is_empty() {
        let merged = take_chars(&merged_lines.join("\n"), CORE_LIMIT);
        if write_atomic(core_dest, &merged).is_ok() {
            migrated = true;
        }
    }

    let mut notes = Vec::new();
    let mut sessions = Vec::new();
    let old_sqlite = home.join("memory.sqlite");
    if old_sqlite.exists()
        && let Ok(conn) = Connection::open_with_flags(&old_sqlite, OpenFlags::SQLITE_OPEN_READ_ONLY)
    {
        if let Ok(mut stmt) = conn.prepare("SELECT kind, text, created FROM memories ORDER BY id")
            && let Ok(rows) = stmt.query_map([], |row| {
                let kind: String = row
                    .get::<_, Option<String>>(0)?
                    .unwrap_or_else(|| "fact".to_owned());
                let text: String = row.get::<_, Option<String>>(1)?.unwrap_or_default();
                let created: f64 = row.get::<_, Option<f64>>(2)?.unwrap_or(0.0);
                Ok(LegacyNote {
                    kind,
                    text,
                    created: if created > 0.0 {
                        created
                    } else {
                        now_seconds()
                    },
                })
            })
        {
            for note in rows.flatten() {
                notes.push(note);
            }
        }

        if let Ok(mut stmt) =
            conn.prepare("SELECT ended, summary FROM sessions ORDER BY id DESC LIMIT 30")
            && let Ok(rows) = stmt.query_map([], |row| {
                let ended: f64 = row.get::<_, Option<f64>>(0)?.unwrap_or(0.0);
                let summary: String = row.get::<_, Option<String>>(1)?.unwrap_or_default();
                Ok((ended, summary))
            })
        {
            let mut collected: Vec<(f64, String)> = Vec::new();
            for (ended, summary) in rows.flatten() {
                if !summary.trim().is_empty() {
                    collected.push((if ended > 0.0 { ended } else { now_seconds() }, summary));
                }
            }
            collected.reverse();
            sessions = collected;
        }
    }

    LegacyMigration {
        migrated,
        notes,
        sessions,
    }
}
