use crate::payload::{ICON_BYTES, PAYLOAD_VERSION, verify_embedded_payload};
use crate::version::{InstallAction, classify_install};
use crate::win::{SetupError, current_layout, process, registry, shortcut, webview2};
use std::env;
use std::fs;
use std::path::Path;

#[derive(Debug, Clone)]
pub struct InstallReport {
    pub action: InstallAction,
    pub version: String,
    pub webview2_note: String,
    pub closed_running: bool,
    pub app_exe: std::path::PathBuf,
}

pub fn run_install<F>(
    force_webview2_missing: bool,
    mut on_progress: F,
) -> Result<InstallReport, SetupError>
where
    F: FnMut(f32, &str),
{
    on_progress(0.05, "Verifying package integrity...");
    let payload = verify_embedded_payload()?;

    let layout = current_layout()?;
    let existing = registry::installed_version();
    let action = classify_install(existing.as_deref(), PAYLOAD_VERSION);

    on_progress(0.12, "Checking WebView2 Runtime...");
    let webview2_note = webview2::ensure_webview2(force_webview2_missing, |p, msg| {
        on_progress(p, msg);
    })?;

    let running = process::find_running_friday_pids()?;
    let closed_running = if running.is_empty() {
        false
    } else {
        on_progress(0.50, "Closing running Friday...");
        process::close_running_friday()?
    };

    on_progress(0.60, "Preparing install folder...");
    fs::create_dir_all(&layout.install_dir)
        .map_err(|err| SetupError::Filesystem(format!("create install dir: {err}")))?;

    on_progress(0.70, "Copying Friday...");
    atomic_write(&layout.app_exe, payload)?;
    atomic_write(&layout.icon_file, ICON_BYTES)?;

    on_progress(0.82, "Registering uninstaller...");
    copy_self_if_needed(&layout.setup_exe)?;

    let setup_bytes = fs::metadata(&layout.setup_exe).map_or(0, |m| m.len());
    let total_bytes = u64::try_from(payload.len())
        .unwrap_or(0)
        .saturating_add(u64::try_from(ICON_BYTES.len()).unwrap_or(0))
        .saturating_add(setup_bytes);
    let reg_values = layout.registry_values(PAYLOAD_VERSION, total_bytes);

    on_progress(0.90, "Writing shortcuts and startup...");
    registry::write_install_entries(&layout, &reg_values)?;
    shortcut::create_start_menu_shortcut(&layout)?;

    on_progress(1.0, "Friday is ready");
    Ok(InstallReport {
        action,
        version: PAYLOAD_VERSION.to_owned(),
        webview2_note,
        closed_running,
        app_exe: layout.app_exe,
    })
}

fn atomic_write(dest: &Path, bytes: &[u8]) -> Result<(), SetupError> {
    let tmp = dest.with_extension("tmp");
    fs::write(&tmp, bytes)
        .map_err(|err| SetupError::Filesystem(format!("write {}: {err}", tmp.display())))?;
    if dest.exists() {
        fs::remove_file(dest)
            .map_err(|err| SetupError::Filesystem(format!("replace {}: {err}", dest.display())))?;
    }
    fs::rename(&tmp, dest)
        .map_err(|err| SetupError::Filesystem(format!("install {}: {err}", dest.display())))?;
    Ok(())
}

fn copy_self_if_needed(dest: &Path) -> Result<(), SetupError> {
    let current =
        env::current_exe().map_err(|err| SetupError::Filesystem(format!("current_exe: {err}")))?;
    if same_path(&current, dest) {
        return Ok(());
    }
    let tmp = dest.with_extension("tmp");
    fs::copy(&current, &tmp)
        .map_err(|err| SetupError::Filesystem(format!("copy uninstaller: {err}")))?;
    if dest.exists() {
        fs::remove_file(dest)
            .map_err(|err| SetupError::Filesystem(format!("replace uninstaller: {err}")))?;
    }
    fs::rename(&tmp, dest)
        .map_err(|err| SetupError::Filesystem(format!("install uninstaller: {err}")))?;
    Ok(())
}

fn same_path(a: &Path, b: &Path) -> bool {
    let ca = fs::canonicalize(a).unwrap_or_else(|_| a.to_path_buf());
    let cb = fs::canonicalize(b).unwrap_or_else(|_| b.to_path_buf());
    ca.to_string_lossy()
        .eq_ignore_ascii_case(&cb.to_string_lossy())
}
