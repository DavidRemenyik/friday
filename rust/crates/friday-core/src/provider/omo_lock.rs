use std::fs;
use std::path::Path;
use std::time::{Duration, Instant, SystemTime};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use serde_json::Value;

use super::error::ProviderError;

const LOCK_TIMEOUT: Duration = Duration::from_secs(10);
const LOCK_POLL: Duration = Duration::from_millis(100);

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct LockStamp(u64);

pub(crate) fn decode_jwt_exp(token: &str) -> Option<f64> {
    let segment = token.split('.').nth(1)?;
    let mut b64 = segment.replace('-', "+").replace('_', "/");
    let pad = (4 - (b64.len() % 4)) % 4;
    for _ in 0..pad {
        b64.push('=');
    }
    let decoded = STANDARD.decode(b64).ok()?;
    let json: Value = serde_json::from_slice(&decoded).ok()?;
    json.get("exp").and_then(Value::as_f64)
}

pub(crate) async fn acquire_lock(lock: &Path) -> Result<LockStamp, ProviderError> {
    let deadline = Instant::now() + LOCK_TIMEOUT;
    loop {
        match create_lock_dir(lock) {
            Ok(()) => {
                return lock_stamp(lock)
                    .ok_or_else(|| ProviderError::new("Could not lock omo's sign-ins."));
            }
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => {
                if let Ok(meta) = fs::metadata(lock)
                    && let Ok(modified) = meta.modified()
                    && SystemTime::now()
                        .duration_since(modified)
                        .is_ok_and(|age| age > LOCK_TIMEOUT)
                    && fs::remove_dir(lock).is_ok()
                {
                    continue;
                }
                if Instant::now() >= deadline {
                    return Err(ProviderError::new("omo's sign-ins are busy. Try again."));
                }
                tokio::time::sleep(LOCK_POLL).await;
            }
            Err(_) => return Err(ProviderError::new("Could not lock omo's sign-ins.")),
        }
    }
}

pub(crate) fn owns_lock(lock: &Path, owner: LockStamp) -> bool {
    lock_stamp(lock) == Some(owner)
}

fn create_lock_dir(lock: &Path) -> std::io::Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt as _;
        let mut builder = fs::DirBuilder::new();
        builder.mode(0o700);
        builder.create(lock)
    }
    #[cfg(not(unix))]
    {
        fs::create_dir(lock)
    }
}

fn lock_stamp(lock: &Path) -> Option<LockStamp> {
    let meta = fs::metadata(lock).ok()?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt as _;
        Some(LockStamp(meta.ino()))
    }
    #[cfg(not(unix))]
    {
        let nanos = meta
            .modified()
            .ok()?
            .duration_since(std::time::UNIX_EPOCH)
            .ok()?
            .as_nanos();
        #[expect(
            clippy::cast_possible_truncation,
            reason = "monotonic low bits identify lock"
        )]
        Some(LockStamp(nanos as u64))
    }
}
