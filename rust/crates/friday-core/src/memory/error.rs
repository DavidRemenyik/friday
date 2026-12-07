use std::path::PathBuf;

use serde::{Deserialize, Serialize};
use thiserror::Error;

#[derive(Debug, Clone, PartialEq)]
pub struct Item {
    pub id: String,
    pub kind: String,
    pub title: String,
    pub text: String,
    pub updated: f64,
    pub links: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Commit {
    pub id: String,
    pub date: String,
    pub message: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DreamState {
    #[serde(default)]
    pub last_dream_at: f64,
}

#[derive(Debug, Error)]
pub enum MemoryError {
    #[error("I/O error at {path}: {source}")]
    Io {
        path: PathBuf,
        #[source]
        source: std::io::Error,
    },
    #[error("git error: {0}")]
    Git(String),
    #[error("sqlite migration error: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("model error: {0}")]
    Model(String),
    #[error("invalid JSON reply from model {model}: {snippet}")]
    InvalidModelJson { model: String, snippet: String },
}
