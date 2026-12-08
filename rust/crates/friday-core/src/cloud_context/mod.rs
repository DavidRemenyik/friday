mod batch;
pub mod crypto;
mod ops;
pub mod selftest;
mod selftest_checks;
mod selftest_routes;
mod selftest_server;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::account::{Account, CloudRequest};
use crate::home::FridayHome;
use crate::memory::Memory;
use crate::settings::Settings;

pub use crypto::{
    CloudContextError, extract_uid, file_extension, file_id, open, saved_file_path, seal,
    sha256_hex, store_saved_file,
};
pub use selftest::selftest;

pub(super) const REQUEST_TIMEOUT: Duration = Duration::from_secs(30);

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct FacePreferences {
    pub avatar: String,
    pub color: String,
    pub mood: String,
    pub updated: f64,
}

impl Default for FacePreferences {
    fn default() -> Self {
        Self {
            avatar: "classic".to_owned(),
            color: "mint".to_owned(),
            mood: "happy".to_owned(),
            updated: 0.0,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub(super) struct SyncState {
    pub(super) uid: String,
    pub(super) digest: Option<String>,
    pub(super) synced: Option<f64>,
    #[serde(default)]
    pub(super) hashes: BTreeMap<String, String>,
    #[serde(default)]
    pub(super) files: Vec<String>,
}

pub(super) struct SyncRecord {
    pub(super) id: String,
    pub(super) plain: Vec<u8>,
    pub(super) hash: String,
    pub(super) delete_after: Option<i64>,
}

pub(super) struct SyncChange {
    pub(super) id: String,
    pub(super) sealed: Option<String>,
    pub(super) hash: Option<String>,
    pub(super) delete_after: Option<i64>,
}

pub type TaskConsentFn = Box<dyn Fn(&str) -> bool + Send + Sync>;

pub struct CloudContext {
    pub(super) account: Arc<Account>,
    pub(super) settings: Arc<Settings>,
    pub(super) memory: Arc<Memory>,
    pub(super) key_file: PathBuf,
    pub(super) state_file: PathBuf,
    pub(super) prefs_file: PathBuf,
    pub(super) state: Option<SyncState>,
    pub(super) on_task: Option<TaskConsentFn>,
}

impl std::fmt::Debug for CloudContext {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("CloudContext")
            .field("key_file", &self.key_file)
            .field("state_file", &self.state_file)
            .finish_non_exhaustive()
    }
}

impl CloudContext {
    pub fn new(
        home: &FridayHome,
        settings: Arc<Settings>,
        account: Arc<Account>,
        memory: Arc<Memory>,
    ) -> Self {
        let state_file = home.join("cloud-sync.json");
        let state = fs::read(&state_file)
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok());
        Self {
            account,
            settings,
            memory,
            key_file: home.join("vault.key"),
            state_file,
            prefs_file: home.join("face-preferences.json"),
            state,
            on_task: None,
        }
    }

    pub fn set_task_consent(&mut self, handler: TaskConsentFn) {
        self.on_task = Some(handler);
    }

    pub fn key_file(&self) -> &PathBuf {
        &self.key_file
    }

    pub fn state_file(&self) -> &PathBuf {
        &self.state_file
    }

    pub fn reset_sync_state(&mut self) {
        self.state = None;
    }

    pub async fn sync(&mut self) -> Result<(), CloudContextError> {
        let (key, fresh_key) = crypto::load_or_create_vault_key(&self.key_file, &self.state_file)?;
        if fresh_key {
            self.state = None;
        }
        let token = self.account.id_token().await?;
        let uid = extract_uid(token.expose())?;
        if self.state.as_ref().is_some_and(|s| s.uid != uid) {
            self.state = None;
        }
        match self.push(&key, &uid).await {
            Ok(()) => Ok(()),
            Err(CloudContextError::Account(crate::AccountError::ServiceError {
                status: 409,
                ..
            })) => {
                if let Some(state) = &mut self.state {
                    state.digest = None;
                }
                self.push(&key, &uid).await
            }
            Err(err) => Err(err),
        }
    }

    pub async fn create_token(&self, name: &str, write: bool) -> Result<String, CloudContextError> {
        let body = serde_json::to_vec(&json!({
            "name": name,
            "tools": [],
            "write": write,
            "days": 365
        }))?;
        let bytes = self
            .account
            .context_request(
                &CloudRequest::post("context/tokens", Some(&body), REQUEST_TIMEOUT),
                false,
            )
            .await?;
        let reply: Value = serde_json::from_slice(&bytes)?;
        reply
            .get("token")
            .and_then(Value::as_str)
            .map(ToOwned::to_owned)
            .ok_or_else(|| CloudContextError::Open("missing token in reply".to_owned()))
    }

    pub async fn erase(&mut self) -> Result<(), CloudContextError> {
        let req = CloudRequest {
            path: "context",
            method: reqwest::Method::DELETE,
            body: None,
            timeout: REQUEST_TIMEOUT,
        };
        let _resp = self.account.context_request(&req, false).await?;
        for file in [&self.key_file, &self.state_file] {
            if file.exists() {
                fs::remove_file(file)?;
            }
        }
        self.state = None;
        Ok(())
    }

    async fn push(&mut self, key: &[u8; 32], uid: &str) -> Result<(), CloudContextError> {
        let is_fresh = self.state.is_none();
        let mut current = self.state.take().unwrap_or_else(|| SyncState {
            uid: uid.to_owned(),
            ..SyncState::default()
        });
        if current.digest.is_none() {
            current.digest = Some(self.release_key(key).await?);
        }
        if is_fresh {
            let bytes = self
                .account
                .context_request(&CloudRequest::get("context/ids", REQUEST_TIMEOUT), false)
                .await?;
            let reply: Value = serde_json::from_slice(&bytes)?;
            if let Some(ids) = reply.get("ids").and_then(Value::as_array) {
                for id in ids.iter().filter_map(Value::as_str) {
                    if !id.starts_with("chat:") && id != "preferences" {
                        current.hashes.insert(id.to_owned(), String::new());
                    }
                }
            }
        }
        self.state = Some(current);
        self.save_state()?;
        self.pull_inbox(key, uid).await?;
        self.sync_preferences().await?;

        let records = self.collect_records();
        let present: BTreeSet<String> = records.iter().map(|r| r.id.clone()).collect();
        let known = self
            .state
            .as_ref()
            .map(|s| s.hashes.clone())
            .unwrap_or_default();
        let mut changes = Vec::new();
        for record in records {
            if known.get(&record.id).map(String::as_str) != Some(record.hash.as_str()) {
                let sealed = seal(&record.plain, key, &format!("{uid}|{}", record.id))?;
                changes.push(SyncChange {
                    id: record.id,
                    sealed: Some(sealed),
                    hash: Some(record.hash),
                    delete_after: record.delete_after,
                });
            }
        }
        for id in known.keys() {
            if !present.contains(id) {
                changes.push(SyncChange {
                    id: id.clone(),
                    sealed: None,
                    hash: None,
                    delete_after: None,
                });
            }
        }
        self.send_batches(changes).await?;
        self.upload_files().await?;
        if let Some(state) = &mut self.state {
            state.synced = Some(now_secs());
        }
        self.save_state()
    }
}

pub(super) fn now_secs() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}
