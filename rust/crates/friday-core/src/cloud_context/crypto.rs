use std::fs;
use std::io::Write as _;
use std::path::{Path, PathBuf};

use base64::Engine as _;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use ring::aead::{AES_256_GCM, Aad, LessSafeKey, Nonce, UnboundKey};
use sha2::{Digest as _, Sha256};
use thiserror::Error;

use crate::account::permissions::{create_restricted_temp, ensure_owner_only};

#[derive(Debug, Error)]
pub enum CloudContextError {
    #[error("cloud context is not configured")]
    NotConfigured,
    #[error("could not read the Friday account id")]
    InvalidAccountId,
    #[error("could not seal cloud record: {0}")]
    Seal(String),
    #[error("could not open cloud record: {0}")]
    Open(String),
    #[error("cloud context I/O failed: {0}")]
    Io(#[from] std::io::Error),
    #[error("cloud context serialization failed: {0}")]
    Json(#[from] serde_json::Error),
    #[error("cloud context account error: {0}")]
    Account(#[from] crate::AccountError),
    #[error("cloud context attestation error: {0}")]
    Sealed(#[from] friday_cloud::SealedError),
}

pub fn load_or_create_vault_key(
    key_file: &Path,
    state_file: &Path,
) -> Result<([u8; 32], bool), CloudContextError> {
    if let Ok(bytes) = fs::read(key_file)
        && bytes.len() == 32
    {
        let mut key = [0u8; 32];
        key.copy_from_slice(&bytes);
        return Ok((key, false));
    }
    let mut key = [0u8; 32];
    getrandom::fill(&mut key).map_err(|err| CloudContextError::Seal(err.to_string()))?;
    if let Some(parent) = key_file.parent() {
        fs::create_dir_all(parent)?;
    }
    let dir = key_file.parent().unwrap_or_else(|| Path::new("."));
    let mut tmp = create_restricted_temp(dir)?;
    tmp.write_all(&key)?;
    tmp.flush()?;
    tmp.persist(key_file)
        .map_err(|err| CloudContextError::Io(err.error))?;
    ensure_owner_only(key_file)?;
    if state_file.exists() {
        fs::remove_file(state_file)?;
    }
    Ok((key, true))
}

pub fn seal(plain: &[u8], key: &[u8; 32], aad: &str) -> Result<String, CloudContextError> {
    let mut nonce_bytes = [0u8; 12];
    getrandom::fill(&mut nonce_bytes).map_err(|err| CloudContextError::Seal(err.to_string()))?;
    let unbound = UnboundKey::new(&AES_256_GCM, key)
        .map_err(|_| CloudContextError::Seal("invalid AES key".to_owned()))?;
    let less_safe = LessSafeKey::new(unbound);
    let mut in_out = plain.to_vec();
    less_safe
        .seal_in_place_append_tag(
            Nonce::assume_unique_for_key(nonce_bytes),
            Aad::from(aad.as_bytes()),
            &mut in_out,
        )
        .map_err(|_| CloudContextError::Seal("AES-GCM seal failed".to_owned()))?;
    let mut combined = Vec::with_capacity(12 + in_out.len());
    combined.extend_from_slice(&nonce_bytes);
    combined.extend_from_slice(&in_out);
    Ok(STANDARD.encode(&combined))
}

pub fn open(sealed_b64: &str, key: &[u8; 32], aad: &str) -> Result<Vec<u8>, CloudContextError> {
    let combined = STANDARD
        .decode(sealed_b64)
        .map_err(|err| CloudContextError::Open(err.to_string()))?;
    if combined.len() < 12 + 16 {
        return Err(CloudContextError::Open("ciphertext too short".to_owned()));
    }
    let (nonce_slice, cipher) = combined.split_at(12);
    let mut nonce_bytes = [0u8; 12];
    nonce_bytes.copy_from_slice(nonce_slice);
    let unbound = UnboundKey::new(&AES_256_GCM, key)
        .map_err(|_| CloudContextError::Open("invalid AES key".to_owned()))?;
    let less_safe = LessSafeKey::new(unbound);
    let mut buf = cipher.to_vec();
    let plain = less_safe
        .open_in_place(
            Nonce::assume_unique_for_key(nonce_bytes),
            Aad::from(aad.as_bytes()),
            &mut buf,
        )
        .map_err(|_| CloudContextError::Open("AES-GCM authentication failed".to_owned()))?;
    Ok(plain.to_vec())
}

pub fn sha256_hex(data: &[u8]) -> String {
    let digest = Sha256::digest(data);
    let mut hex = String::with_capacity(64);
    for byte in digest {
        use std::fmt::Write as _;
        let _ok = write!(hex, "{byte:02x}");
    }
    hex
}

pub fn file_id(data: &[u8]) -> String {
    format!("file:{}", sha256_hex(data))
}

pub fn file_extension(data: &[u8]) -> &'static str {
    if data.starts_with(&[0xFF, 0xD8]) {
        return "jpg";
    }
    if data.starts_with(&[0x89, 0x50, 0x4E, 0x47]) {
        return "png";
    }
    if data.starts_with(b"%PDF") {
        return "pdf";
    }
    if data.starts_with(b"GIF8") {
        return "gif";
    }
    if data.starts_with(b"caff") {
        return "caf";
    }
    if data.get(4..8) == Some(b"ftyp")
        && let Some(brand) = data.get(8..12)
    {
        if matches!(brand, b"heic" | b"heix" | b"mif1") {
            return "heic";
        }
        if brand.starts_with(b"M4A") {
            return "m4a";
        }
        return "mp4";
    }
    "bin"
}

pub fn extract_uid(token: &str) -> Result<String, CloudContextError> {
    let mut test_parts = token.split(':');
    if test_parts.next() == Some("test")
        && let Some(uid) = test_parts.next()
        && !uid.is_empty()
    {
        return Ok(uid.to_owned());
    }
    let parts: Vec<&str> = token.split('.').collect();
    let payload_b64 = parts
        .get(1)
        .filter(|_| parts.len() == 3)
        .ok_or(CloudContextError::InvalidAccountId)?;
    let decoded = URL_SAFE_NO_PAD
        .decode(payload_b64)
        .map_err(|_| CloudContextError::InvalidAccountId)?;
    let claims: serde_json::Value =
        serde_json::from_slice(&decoded).map_err(|_| CloudContextError::InvalidAccountId)?;
    claims
        .get("user_id")
        .or_else(|| claims.get("sub"))
        .and_then(serde_json::Value::as_str)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned)
        .ok_or(CloudContextError::InvalidAccountId)
}

pub fn store_saved_file(
    memory_root: &Path,
    data: &[u8],
    ext: &str,
) -> Result<String, CloudContextError> {
    let hash = sha256_hex(data);
    let dir = memory_root.join("files");
    fs::create_dir_all(&dir)?;
    let clean_ext = ext.trim_start_matches('.');
    let name = if clean_ext.is_empty() {
        hash.clone()
    } else {
        format!("{hash}.{clean_ext}")
    };
    fs::write(dir.join(name), data)?;
    Ok(format!("file:{hash}"))
}

pub fn saved_file_path(memory_root: &Path, id: &str) -> Option<PathBuf> {
    let hash = id.strip_prefix("file:")?;
    if hash.len() != 64 || !hash.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let dir = memory_root.join("files");
    let entries = fs::read_dir(&dir).ok()?;
    for entry in entries.flatten() {
        let name = entry.file_name();
        let name_str = name.to_string_lossy();
        if name_str == hash || name_str.starts_with(&format!("{hash}.")) {
            return Some(entry.path());
        }
    }
    None
}
