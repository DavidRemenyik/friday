use std::path::PathBuf;

use thiserror::Error;

#[derive(Debug, Error)]
pub enum CoreError {
    #[error("could not determine user data directory")]
    NoDataDir,
    #[error("could not determine user home directory")]
    NoHomeDir,
    #[error("selftest requires FRIDAY_HOME to point to a scratch folder")]
    MissingScratchHome,
    #[error("I/O error at {path}: {source}")]
    Io {
        path: PathBuf,
        #[source]
        source: std::io::Error,
    },
    #[error("invalid JSON in {path}: {source}")]
    Json {
        path: PathBuf,
        #[source]
        source: serde_json::Error,
    },
}

#[derive(Debug, Error)]
#[error("{message}")]
pub struct FridayError {
    pub message: String,
    pub status: Option<u16>,
}

impl FridayError {
    pub fn new(message: impl Into<String>) -> Self {
        Self {
            message: message.into(),
            status: None,
        }
    }

    pub fn with_status(message: impl Into<String>, status: u16) -> Self {
        Self {
            message: message.into(),
            status: Some(status),
        }
    }
}
