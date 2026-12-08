use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::io::Write as _;
use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::account::permissions;
use crate::log::Log;
use crate::memory::{Memory, MemoryItem};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Reminder {
    pub id: String,
    pub text: String,
    pub at: f64,
    pub repeat: String,
    pub every_minutes: Option<i64>,
    pub prompt: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProactiveSettings {
    #[serde(default = "default_true")]
    pub nudges: bool,
    #[serde(default)]
    pub morning_brief: bool,
    #[serde(default = "default_morning_time")]
    pub morning_time: String,
    #[serde(default)]
    pub evening_wrap: bool,
    #[serde(default = "default_evening_time")]
    pub evening_time: String,
}

const fn default_true() -> bool {
    true
}

fn default_morning_time() -> String {
    "08:45".to_owned()
}

fn default_evening_time() -> String {
    "16:45".to_owned()
}

impl Default for ProactiveSettings {
    fn default() -> Self {
        Self {
            nudges: true,
            morning_brief: false,
            morning_time: default_morning_time(),
            evening_wrap: false,
            evening_time: default_evening_time(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProactiveMessage {
    pub at: f64,
    pub kind: String,
    pub text: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct StoreData {
    #[serde(default)]
    pub(super) reminders: Vec<Reminder>,
    #[serde(default)]
    pub(super) settings: ProactiveSettings,
    #[serde(default)]
    pub(super) last_brief: BTreeMap<String, String>,
    #[serde(default)]
    pub(super) history: Vec<ProactiveMessage>,
}

pub(super) fn load_store(file: &Path) -> StoreData {
    fs::read(file)
        .ok()
        .and_then(|bytes| serde_json::from_slice(&bytes).ok())
        .unwrap_or_default()
}

pub(super) fn save_store(file: &Path, fallback_dir: &Path, next: &StoreData) -> bool {
    let Ok(bytes) = serde_json::to_vec(next) else {
        return false;
    };
    let dir = file.parent().unwrap_or(fallback_dir);
    let res = (|| -> std::io::Result<()> {
        let mut tmp = permissions::create_restricted_temp(dir)?;
        tmp.write_all(&bytes)?;
        tmp.as_file().sync_all()?;
        tmp.persist(file).map_err(|err| err.error)?;
        permissions::ensure_owner_only(file)?;
        Ok(())
    })();
    if let Err(err) = res {
        Log::write(&format!("proactive: save failed: {err}"));
        return false;
    }
    true
}

#[derive(Debug, Default, Serialize, Deserialize)]
struct RecallState {
    #[serde(default)]
    since: f64,
    #[serde(default)]
    last: HashMap<String, f64>,
}

pub(super) fn resurface_note(memory: &Memory, query: &str, now: f64) -> Option<MemoryItem> {
    let recall_path = memory.root().join(".recall-state.json");
    let mut recall_state: RecallState = fs::read(&recall_path)
        .ok()
        .and_then(|bytes| serde_json::from_slice(&bytes).ok())
        .unwrap_or_else(|| RecallState {
            since: now,
            last: HashMap::new(),
        });
    let notes: Vec<MemoryItem> = memory
        .all_notes()
        .into_iter()
        .filter(|n| {
            !n.id.starts_with("inbox/") && n.kind != "meeting" && now - n.updated > 2.0 * 86_400.0
        })
        .collect();
    let has_saved = notes.iter().any(|n| n.kind == "saved");
    let pool: Vec<MemoryItem> = if has_saved {
        notes.into_iter().filter(|n| n.kind == "saved").collect()
    } else {
        notes
    };
    let fresh: Vec<MemoryItem> = pool
        .into_iter()
        .filter(|n| {
            let last = recall_state.last.get(&n.id).copied().unwrap_or(0.0);
            now - last > 14.0 * 86_400.0
        })
        .collect();
    if fresh.is_empty() {
        return None;
    }
    let ids: HashSet<&str> = fresh.iter().map(|n| n.id.as_str()).collect();
    let pick = memory
        .search(query, 40)
        .into_iter()
        .find(|item| ids.contains(item.id.as_str()))
        .or_else(|| {
            fresh.into_iter().min_by(|a, b| {
                let la = recall_state.last.get(&a.id).copied().unwrap_or(0.0);
                let lb = recall_state.last.get(&b.id).copied().unwrap_or(0.0);
                la.total_cmp(&lb)
                    .then_with(|| a.updated.total_cmp(&b.updated))
            })
        })?;
    recall_state.last.insert(pick.id.clone(), now);
    if let Ok(bytes) = serde_json::to_vec(&recall_state) {
        let _written = fs::write(&recall_path, bytes);
    }
    Some(pick)
}
