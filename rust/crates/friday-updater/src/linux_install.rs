use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};

use crate::atomic_swap::commit_atomic_swaps;
use crate::download::VerifiedDownload;
use crate::error::UpdaterError;
use crate::linux_archive::{refresh_desktop_caches, render_desktop_entry, unpack_tarball_safely};
use crate::platform::TargetOs;

pub const DEFAULT_MAX_UNPACKED_BYTES: u64 = 512 * 1024 * 1024;
const ICON_SIZES: &[&str] = &["32x32", "128x128", "256x256", "512x512"];

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LinuxInstallRoots {
    pub bin_dir: PathBuf,
    pub data_home: PathBuf,
    pub config_home: PathBuf,
    pub state_home: PathBuf,
}

impl LinuxInstallRoots {
    pub fn from_home(home: &Path) -> Self {
        Self {
            bin_dir: home.join(".local").join("bin"),
            data_home: home.join(".local").join("share"),
            config_home: home.join(".config"),
            state_home: home.join(".local").join("state"),
        }
    }

    pub fn from_env() -> Result<Self, UpdaterError> {
        let home = std::env::var_os("HOME").map(PathBuf::from).ok_or_else(|| {
            UpdaterError::InstallFailed {
                path: PathBuf::from("~"),
                message: "HOME is not set".to_owned(),
            }
        })?;
        let data_home = non_empty_env_path("XDG_DATA_HOME")
            .unwrap_or_else(|| home.join(".local").join("share"));
        let config_home =
            non_empty_env_path("XDG_CONFIG_HOME").unwrap_or_else(|| home.join(".config"));
        let state_home = non_empty_env_path("XDG_STATE_HOME")
            .unwrap_or_else(|| home.join(".local").join("state"));
        Ok(Self {
            bin_dir: home.join(".local").join("bin"),
            data_home,
            config_home,
            state_home,
        })
    }

    pub fn bin_path(&self) -> PathBuf {
        self.bin_dir.join("friday")
    }

    pub fn manifest_path(&self) -> PathBuf {
        self.state_home.join("friday").join("install-manifest.txt")
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LinuxInstallOptions {
    pub max_unpacked_bytes: u64,
    pub refresh_desktop_caches: bool,
}

impl Default for LinuxInstallOptions {
    fn default() -> Self {
        Self {
            max_unpacked_bytes: DEFAULT_MAX_UNPACKED_BYTES,
            refresh_desktop_caches: true,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LinuxInstallReport {
    pub version: String,
    pub bin_path: PathBuf,
    pub installed_files: Vec<PathBuf>,
}

pub fn install_linux_atomic(
    download: &VerifiedDownload,
    roots: &LinuxInstallRoots,
    options: LinuxInstallOptions,
) -> Result<LinuxInstallReport, UpdaterError> {
    if download.release().platform.os != TargetOs::Linux {
        return Err(UpdaterError::InstallFailed {
            path: roots.bin_path(),
            message: format!(
                "refusing non-Linux release '{}' for Linux install",
                download.release().platform
            ),
        });
    }

    let extract_dir = tempfile::Builder::new()
        .prefix("friday-update-extract-")
        .tempdir()
        .map_err(|source| UpdaterError::Io {
            path: std::env::temp_dir(),
            source,
        })?;

    let stem = download.release().linux_stem();
    unpack_tarball_safely(
        download.staged_path(),
        extract_dir.path(),
        &stem,
        options.max_unpacked_bytes,
    )?;

    let src_root = extract_dir.path().join(&stem);
    let src_bin = src_root.join("bin").join("friday");
    if !src_bin.is_file() {
        return Err(UpdaterError::InvalidArchive(
            "archive missing bin/friday".to_owned(),
        ));
    }

    fs::create_dir_all(&roots.bin_dir).map_err(|source| UpdaterError::Io {
        path: roots.bin_dir.clone(),
        source,
    })?;
    let canonical_bin_dir =
        fs::canonicalize(&roots.bin_dir).map_err(|source| UpdaterError::Io {
            path: roots.bin_dir.clone(),
            source,
        })?;
    let bin_path = canonical_bin_dir.join("friday");
    let manifest_path = roots.manifest_path();

    let payloads = collect_payloads(&src_root, &src_bin, &bin_path, roots, &manifest_path)?;
    let previous_manifest = read_manifest_paths(&manifest_path);
    let installed_files: Vec<PathBuf> = payloads.iter().map(|(p, _, _)| p.clone()).collect();
    commit_atomic_swaps(&payloads)?;

    let kept: BTreeSet<PathBuf> = installed_files.iter().cloned().collect();
    for stale in previous_manifest {
        if !kept.contains(&stale) && stale != manifest_path {
            let _removed = fs::remove_file(stale);
        }
    }

    if options.refresh_desktop_caches {
        refresh_desktop_caches(&roots.data_home);
    }

    Ok(LinuxInstallReport {
        version: download.release().version.to_string(),
        bin_path,
        installed_files,
    })
}

fn collect_payloads(
    src_root: &Path,
    src_bin: &Path,
    bin_path: &Path,
    roots: &LinuxInstallRoots,
    manifest_path: &Path,
) -> Result<Vec<(PathBuf, Vec<u8>, u32)>, UpdaterError> {
    let mut payloads: Vec<(PathBuf, Vec<u8>, u32)> = Vec::new();
    let bin_bytes = fs::read(src_bin).map_err(|source| UpdaterError::Io {
        path: src_bin.to_path_buf(),
        source,
    })?;
    if bin_bytes.is_empty() {
        return Err(UpdaterError::InvalidArchive(
            "archive bin/friday is empty".to_owned(),
        ));
    }
    payloads.push((bin_path.to_path_buf(), bin_bytes, 0o755));

    for size in ICON_SIZES {
        let src_icon = src_root
            .join("share")
            .join("icons")
            .join("hicolor")
            .join(size)
            .join("apps")
            .join("friday.png");
        if src_icon.is_file() {
            let icon_bytes = fs::read(&src_icon).map_err(|source| UpdaterError::Io {
                path: src_icon,
                source,
            })?;
            let dst_icon = roots
                .data_home
                .join("icons")
                .join("hicolor")
                .join(size)
                .join("apps")
                .join("friday.png");
            payloads.push((dst_icon, icon_bytes, 0o644));
        }
    }

    let app_desktop = roots.data_home.join("applications").join("friday.desktop");
    let autostart_desktop = roots.config_home.join("autostart").join("friday.desktop");
    payloads.push((
        app_desktop,
        render_desktop_entry(bin_path, false).into_bytes(),
        0o644,
    ));
    payloads.push((
        autostart_desktop,
        render_desktop_entry(bin_path, true).into_bytes(),
        0o644,
    ));

    let mut manifest_lines: Vec<String> = payloads
        .iter()
        .map(|(path, _, _)| path.to_string_lossy().into_owned())
        .collect();
    manifest_lines.push(manifest_path.to_string_lossy().into_owned());
    let manifest_body = format!("{}\n", manifest_lines.join("\n"));
    payloads.push((
        manifest_path.to_path_buf(),
        manifest_body.into_bytes(),
        0o644,
    ));
    Ok(payloads)
}

fn read_manifest_paths(manifest_path: &Path) -> Vec<PathBuf> {
    let Ok(text) = fs::read_to_string(manifest_path) else {
        return Vec::new();
    };
    text.lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .map(PathBuf::from)
        .collect()
}

fn non_empty_env_path(key: &str) -> Option<PathBuf> {
    std::env::var_os(key)
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
}
