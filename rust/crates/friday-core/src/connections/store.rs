use std::collections::BTreeMap;
use std::fs;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};

use serde::{Deserialize, Serialize};

use crate::account::permissions;
use crate::error::FridayError;
use crate::home::FridayHome;

use super::discovery::{StoreState, discovery_paths, is_friday, load_claude_config};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct McpServer {
    pub name: String,
    pub command: String,
    #[serde(default)]
    pub args: Vec<String>,
    #[serde(default)]
    pub env: BTreeMap<String, String>,
    #[serde(default = "default_enabled")]
    pub enabled: bool,
    #[serde(default, rename = "skillID", skip_serializing_if = "Option::is_none")]
    pub skill_id: Option<String>,
}

const fn default_enabled() -> bool {
    true
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ConnectionPhase {
    Connecting,
    Ready,
    Failed,
    Disabled,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ConnectionStatus {
    pub phase: ConnectionPhase,
    pub reason: Option<String>,
    pub tool_count: usize,
}

#[derive(Debug)]
pub struct ConnectionsStore {
    file: PathBuf,
    user_home: Option<PathBuf>,
    state: Mutex<StoreState>,
}

impl ConnectionsStore {
    pub fn for_home(home: &FridayHome, user_home: Option<PathBuf>) -> Self {
        Self {
            file: home.join("connections.json"),
            user_home,
            state: Mutex::new(StoreState::default()),
        }
    }

    pub fn file(&self) -> &Path {
        &self.file
    }

    pub fn reload(&self) -> Result<(), FridayError> {
        let mut next = StoreState::default();
        if let Some(home) = &self.user_home {
            for rel in discovery_paths() {
                load_claude_config(&home.join(rel), &mut next);
            }
        }
        if self.file.exists() {
            let bytes = fs::read(&self.file).map_err(|err| FridayError::new(err.to_string()))?;
            let saved: Vec<McpServer> =
                serde_json::from_slice(&bytes).map_err(|err| FridayError::new(err.to_string()))?;
            for server in saved {
                if !is_friday(&server) && server.skill_id.is_none() {
                    next.local.insert(server.name.clone(), server);
                }
            }
        }
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        *guard = next;
        Ok(())
    }

    pub fn servers(&self) -> Vec<McpServer> {
        let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        let mut merged = guard.discovered.clone();
        for (name, server) in &guard.local {
            merged.insert(name.clone(), server.clone());
        }
        merged.into_values().collect()
    }

    pub fn is_unsupported(&self, name: &str) -> bool {
        let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.unsupported.contains(name)
            && guard
                .local
                .get(name)
                .is_none_or(|server| server.command.is_empty())
    }

    pub fn saved_servers(&self) -> Vec<McpServer> {
        fs::read(&self.file)
            .ok()
            .and_then(|bytes| serde_json::from_slice::<Vec<McpServer>>(&bytes).ok())
            .unwrap_or_default()
    }

    pub fn add(&self, server: McpServer) -> Result<(), FridayError> {
        if server.name.trim().is_empty() || server.command.is_empty() || is_friday(&server) {
            return Err(FridayError::new("Invalid or recursive MCP server"));
        }
        self.edit(&server.name.clone(), Some(server))
    }

    pub fn remove(&self, name: &str) -> Result<(), FridayError> {
        self.edit(name, None)
    }

    pub fn set_enabled(&self, name: &str, enabled: bool) -> Result<(), FridayError> {
        let mut server = {
            let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard
                .local
                .get(name)
                .or_else(|| guard.discovered.get(name))
                .cloned()
                .ok_or_else(|| FridayError::new(format!("Unknown MCP server {name}")))?
        };
        server.enabled = enabled;
        self.edit(name, Some(server))
    }

    fn edit(&self, name: &str, value: Option<McpServer>) -> Result<(), FridayError> {
        let mut saved = match fs::read(&self.file) {
            Ok(bytes) => serde_json::from_slice::<Vec<McpServer>>(&bytes)
                .map_err(|err| FridayError::new(err.to_string()))?,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Vec::new(),
            Err(err) => return Err(FridayError::new(err.to_string())),
        };
        saved.retain(|item| item.name != name);
        if let Some(ref server) = value {
            saved.push(server.clone());
        }
        saved.sort_by(|a, b| a.name.cmp(&b.name));
        write_owner_only_json(&self.file, &saved)?;
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        match value {
            Some(server) => {
                guard.local.insert(name.to_owned(), server);
            }
            None => {
                guard.local.remove(name);
            }
        }
        Ok(())
    }
}

fn write_owner_only_json<T: Serialize>(path: &Path, value: &T) -> Result<(), FridayError> {
    let parent = path
        .parent()
        .ok_or_else(|| FridayError::new("connections path has no parent directory"))?;
    fs::create_dir_all(parent).map_err(|err| FridayError::new(err.to_string()))?;
    let data = serde_json::to_vec_pretty(value).map_err(|err| FridayError::new(err.to_string()))?;
    let mut tmp = permissions::create_restricted_temp(parent)
        .map_err(|err| FridayError::new(err.to_string()))?;
    tmp.write_all(&data)
        .map_err(|err| FridayError::new(err.to_string()))?;
    tmp.as_file()
        .sync_all()
        .map_err(|err| FridayError::new(err.to_string()))?;
    tmp.persist(path)
        .map_err(|err| FridayError::new(err.error.to_string()))?;
    permissions::ensure_owner_only(path).map_err(|err| FridayError::new(err.to_string()))?;
    Ok(())
}
