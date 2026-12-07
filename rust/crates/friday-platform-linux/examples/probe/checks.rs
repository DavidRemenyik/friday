use std::fs::read_to_string;
use std::io::{Read, Write};
use std::net::Shutdown;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use friday_platform::PlatformError;

pub(super) const WHAT: &str = "probe";

pub(super) fn fixture() -> Result<PathBuf, PlatformError> {
    let dir = std::env::var_os("FRIDAY_PROBE_DIR")
        .map(PathBuf::from)
        .ok_or_else(|| failed("start the private GTK fixture using qa/run.sh"))?;
    if dir.join("ready").is_file() {
        Ok(dir)
    } else {
        Err(failed("fixture did not render with keyboard focus"))
    }
}

pub(super) fn assert_entry(dir: &Path, expected: &str) -> Result<(), PlatformError> {
    assert_file(&dir.join("entry"), expected, "GTK fixture text")
}

pub(super) fn assert_file(path: &Path, expected: &str, label: &str) -> Result<(), PlatformError> {
    wait_file(path, |actual| actual == expected)
        .map(|_| ())
        .map_err(|_| {
            let actual = read_to_string(path).unwrap_or_else(|_| "<missing>".into());
            failed(&format!(
                "{label} mismatch: expected {expected:?}, found {actual:?}"
            ))
        })
}

pub(super) fn wait_file(
    path: &Path,
    predicate: impl Fn(&str) -> bool,
) -> Result<String, PlatformError> {
    let deadline = Instant::now() + Duration::from_secs(2);
    loop {
        if let Ok(actual) = read_to_string(path)
            && predicate(&actual)
        {
            return Ok(actual);
        }
        if Instant::now() >= deadline {
            let actual = read_to_string(path).unwrap_or_else(|_| "<missing>".into());
            return Err(failed(&format!(
                "timed out waiting for {} (found {actual:?})",
                path.display()
            )));
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

pub(super) fn hyprland_has_talk_bind() -> Result<bool, PlatformError> {
    let runtime =
        std::env::var_os("XDG_RUNTIME_DIR").ok_or_else(|| failed("XDG_RUNTIME_DIR is not set"))?;
    let signature = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")
        .ok_or_else(|| failed("HYPRLAND_INSTANCE_SIGNATURE is not set"))?;
    let mut socket = PathBuf::from(runtime);
    socket.push("hypr");
    socket.push(signature);
    socket.push(".socket.sock");
    let mut stream = UnixStream::connect(&socket).map_err(|error| error_at(WHAT, error))?;
    stream
        .write_all(b"j/binds")
        .map_err(|error| error_at(WHAT, error))?;
    stream
        .shutdown(Shutdown::Write)
        .map_err(|error| error_at(WHAT, error))?;
    let mut raw = String::new();
    stream
        .read_to_string(&mut raw)
        .map_err(|error| error_at(WHAT, error))?;
    let binds: serde_json::Value =
        serde_json::from_str(&raw).map_err(|error| error_at(WHAT, error))?;
    let found = binds.as_array().is_some_and(|items| {
        items.iter().any(|item| {
            item.get("dispatcher").and_then(serde_json::Value::as_str) == Some("global")
                && item.get("arg").and_then(serde_json::Value::as_str) == Some("friday:talk")
        })
    });
    Ok(found)
}

pub(super) fn error_at(
    what: &'static str,
    error: impl Into<Box<dyn std::error::Error + Send + Sync>>,
) -> PlatformError {
    PlatformError::failed(what, error)
}

pub(super) fn failed(message: &str) -> PlatformError {
    error_at(WHAT, std::io::Error::other(message.to_owned()))
}
