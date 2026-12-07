use std::fmt;
use std::fs;
use std::io::Write;
use std::path::Path;

use serde::{Deserialize, Serialize};

use super::error::AccountError;
use super::permissions;

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct SecretString(String);

impl SecretString {
    pub fn new(value: impl Into<String>) -> Self {
        Self(value.into())
    }

    pub fn expose(&self) -> &str {
        &self.0
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn constant_time_eq(&self, other: &str) -> bool {
        let a = self.0.as_bytes();
        let b = other.as_bytes();
        if a.len() != b.len() {
            return false;
        }
        let mut diff = 0u8;
        for (&lhs, &rhs) in a.iter().zip(b.iter()) {
            diff |= lhs ^ rhs;
        }
        diff == 0
    }
}

impl fmt::Debug for SecretString {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("[REDACTED]")
    }
}

// Mirrors `Account.Credentials` in `Sources/Friday/Account.swift` L28-31.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Credentials {
    #[serde(rename = "refreshToken")]
    pub refresh_token: SecretString,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub email: Option<String>,
}

pub fn load_credentials(path: &Path) -> Option<Credentials> {
    let bytes = fs::read(path).ok()?;
    let creds: Credentials = serde_json::from_slice(&bytes).ok()?;
    if creds.refresh_token.is_empty() {
        return None;
    }
    Some(creds)
}

pub fn store_credentials(path: &Path, creds: &Credentials) -> Result<(), AccountError> {
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent).map_err(|source| AccountError::Io {
        path: parent.to_path_buf(),
        source,
    })?;
    let bytes = serde_json::to_vec(creds)?;

    // Restrict permissions on the empty temp file before writing any credential bytes.
    let mut tmp =
        permissions::create_restricted_temp(parent).map_err(|source| AccountError::Io {
            path: path.to_path_buf(),
            source,
        })?;
    tmp.write_all(&bytes).map_err(|source| AccountError::Io {
        path: path.to_path_buf(),
        source,
    })?;
    tmp.as_file()
        .sync_all()
        .map_err(|source| AccountError::Io {
            path: path.to_path_buf(),
            source,
        })?;
    tmp.persist(path).map_err(|err| AccountError::Io {
        path: path.to_path_buf(),
        source: err.error,
    })?;
    permissions::ensure_owner_only(path).map_err(|source| AccountError::Io {
        path: path.to_path_buf(),
        source,
    })?;
    Ok(())
}

pub fn remove_credentials(path: &Path) -> Result<(), AccountError> {
    match fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(source) => Err(AccountError::Io {
            path: path.to_path_buf(),
            source,
        }),
    }
}
