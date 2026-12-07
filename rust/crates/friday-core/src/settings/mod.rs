mod config;

use std::collections::BTreeMap;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::RwLock;

use serde_json::{Map, Value};
use tempfile::NamedTempFile;
use tokio::sync::broadcast;

use crate::error::CoreError;
use crate::home::FridayHome;

pub use config::vision_max_width;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WakeChange {
    VoiceLanguage,
    WakeWord,
    WakePhrase,
    SpeechEngine,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SpeechEngine {
    Parakeet,
    Apple,
}

impl SpeechEngine {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Parakeet => "parakeet",
            Self::Apple => "apple",
        }
    }

    pub const fn label(self) -> &'static str {
        match self {
            Self::Parakeet => "Parakeet",
            Self::Apple => "Apple",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim() {
            "parakeet" => Some(Self::Parakeet),
            "apple" => Some(Self::Apple),
            _ => None,
        }
    }
}

#[derive(Debug)]
pub struct Settings {
    path: PathBuf,
    stored: RwLock<Map<String, Value>>,
    overrides: BTreeMap<String, String>,
    wake_tx: broadcast::Sender<WakeChange>,
}

impl Settings {
    pub fn load(home: &FridayHome, overrides: BTreeMap<String, String>) -> Result<Self, CoreError> {
        let path = home.join("settings.json");
        let stored = read_settings_map(&path)?;
        let (wake_tx, _) = broadcast::channel(32);
        Ok(Self {
            path,
            stored: RwLock::new(stored),
            overrides,
            wake_tx,
        })
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn subscribe_wake_changes(&self) -> broadcast::Receiver<WakeChange> {
        self.wake_tx.subscribe()
    }

    pub fn raw_string(&self, key: &str) -> Option<String> {
        if let Some(value) = self.overrides.get(key) {
            return Some(value.clone());
        }
        let guard = self
            .stored
            .read()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        guard.get(key).and_then(Value::as_str).map(str::to_owned)
    }

    pub fn raw_bool(&self, key: &str) -> Option<bool> {
        if let Some(value) = self.overrides.get(key) {
            return parse_bool(value);
        }
        let guard = self
            .stored
            .read()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        match guard.get(key)? {
            Value::Bool(b) => Some(*b),
            Value::String(s) => parse_bool(s),
            Value::Number(n) => n.as_i64().and_then(|i| match i {
                0 => Some(false),
                1 => Some(true),
                _ => None,
            }),
            Value::Null | Value::Array(_) | Value::Object(_) => None,
        }
    }

    pub fn raw_i64(&self, key: &str) -> Option<i64> {
        if let Some(value) = self.overrides.get(key) {
            return value.trim().parse::<i64>().ok();
        }
        let guard = self
            .stored
            .read()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        match guard.get(key)? {
            Value::Number(n) => n.as_i64(),
            Value::String(s) => s.trim().parse::<i64>().ok(),
            Value::Null | Value::Bool(_) | Value::Array(_) | Value::Object(_) => None,
        }
    }

    pub fn raw_f64(&self, key: &str) -> Option<f64> {
        if let Some(value) = self.overrides.get(key) {
            return value.trim().parse::<f64>().ok();
        }
        let guard = self
            .stored
            .read()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        match guard.get(key)? {
            Value::Number(n) => n.as_f64(),
            Value::String(s) => s.trim().parse::<f64>().ok(),
            Value::Null | Value::Bool(_) | Value::Array(_) | Value::Object(_) => None,
        }
    }

    pub(crate) fn set_value(&self, key: &str, value: Option<Value>) -> Result<(), CoreError> {
        let snapshot = {
            let mut guard = self
                .stored
                .write()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            match value {
                Some(v) => {
                    guard.insert(key.to_owned(), v);
                }
                None => {
                    guard.remove(key);
                }
            }
            guard.clone()
        };
        write_settings_atomic(&self.path, &snapshot)
    }

    pub(crate) fn notify_wake(&self, change: WakeChange) {
        let _sent = self.wake_tx.send(change).ok();
    }
}

pub fn parse_bool(raw: &str) -> Option<bool> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "true" | "1" | "yes" | "<true/>" => Some(true),
        "false" | "0" | "no" | "<false/>" => Some(false),
        _ => None,
    }
}

pub fn parse_cli_overrides<S: AsRef<str>>(args: &[S]) -> BTreeMap<String, String> {
    let mut map = BTreeMap::new();
    let mut index = 0;
    while let Some(arg) = args.get(index) {
        let token = arg.as_ref();
        if let Some(key) = token.strip_prefix('-')
            && !key.is_empty()
            && !key.starts_with('-')
            && let Some(value) = args.get(index + 1)
        {
            map.insert(key.to_owned(), value.as_ref().to_owned());
            index += 2;
            continue;
        }
        index += 1;
    }
    map
}

fn read_settings_map(path: &Path) -> Result<Map<String, Value>, CoreError> {
    match fs::read_to_string(path) {
        Ok(text) => {
            let value: Value = serde_json::from_str(&text).map_err(|source| CoreError::Json {
                path: path.to_path_buf(),
                source,
            })?;
            Ok(value.as_object().cloned().unwrap_or_default())
        }
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(Map::new()),
        Err(source) => Err(CoreError::Io {
            path: path.to_path_buf(),
            source,
        }),
    }
}

fn write_settings_atomic(path: &Path, map: &Map<String, Value>) -> Result<(), CoreError> {
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent).map_err(|source| CoreError::Io {
        path: parent.to_path_buf(),
        source,
    })?;
    let bytes = serde_json::to_vec_pretty(&Value::Object(map.clone())).map_err(|source| {
        CoreError::Json {
            path: path.to_path_buf(),
            source,
        }
    })?;
    let mut tmp = NamedTempFile::new_in(parent).map_err(|source| CoreError::Io {
        path: parent.to_path_buf(),
        source,
    })?;
    tmp.write_all(&bytes).map_err(|source| CoreError::Io {
        path: path.to_path_buf(),
        source,
    })?;
    tmp.as_file().sync_all().map_err(|source| CoreError::Io {
        path: path.to_path_buf(),
        source,
    })?;
    tmp.persist(path).map_err(|err| CoreError::Io {
        path: path.to_path_buf(),
        source: err.error,
    })?;
    Ok(())
}
