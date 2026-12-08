use std::fs::{self, File};
use std::io::Read as _;
use std::path::{Component, Path, PathBuf};

use flate2::read::GzDecoder;
use tar::Archive;

use crate::error::UpdaterError;

pub const DEFAULT_MAX_APP_UNPACKED_BYTES: u64 = 1024 * 1024 * 1024;

pub fn unpack_app_tarball_safely(
    tarball_path: &Path,
    dest_dir: &Path,
    max_unpacked_bytes: u64,
) -> Result<PathBuf, UpdaterError> {
    let file = File::open(tarball_path).map_err(|source| UpdaterError::Io {
        path: tarball_path.to_path_buf(),
        source,
    })?;
    let mut archive = Archive::new(GzDecoder::new(file));
    let entries = archive
        .entries()
        .map_err(|err| UpdaterError::InvalidArchive(format!("read tar entries: {err}")))?;

    let mut total_unpacked: u64 = 0;
    let mut top_roots = std::collections::BTreeSet::new();

    for entry_result in entries {
        let mut entry = entry_result
            .map_err(|err| UpdaterError::InvalidArchive(format!("corrupt tar entry: {err}")))?;
        let entry_type = entry.header().entry_type();
        let rel = entry
            .path()
            .map_err(|err| UpdaterError::InvalidArchive(format!("invalid tar path: {err}")))?
            .into_owned();
        let clean_rel = validate_relative_path(&rel)?;
        if let Some(first) = clean_rel.components().next() {
            top_roots.insert(first.as_os_str().to_os_string());
        }
        let out_path = dest_dir.join(&clean_rel);

        if entry_type.is_dir() {
            fs::create_dir_all(&out_path).map_err(|source| UpdaterError::Io {
                path: out_path,
                source,
            })?;
            continue;
        }
        if entry_type.is_symlink() {
            let link_target = entry
                .link_name()
                .map_err(|err| UpdaterError::InvalidArchive(format!("invalid symlink: {err}")))?
                .ok_or_else(|| {
                    UpdaterError::InvalidArchive(format!(
                        "symlink '{}' has no target",
                        clean_rel.display()
                    ))
                })?
                .into_owned();
            validate_symlink_stays_inside(&clean_rel, &link_target)?;
            create_symlink_entry(&out_path, &link_target)?;
            continue;
        }
        if !entry_type.is_file() {
            return Err(UpdaterError::InvalidArchive(format!(
                "refusing unsupported tar entry type {entry_type:?}"
            )));
        }

        let mode = entry.header().mode().unwrap_or(0o644);
        total_unpacked = write_regular_entry(
            &mut entry,
            &out_path,
            mode,
            total_unpacked,
            max_unpacked_bytes,
        )?;
    }

    if top_roots.len() == 1
        && let Some(only) = top_roots.into_iter().next()
    {
        let candidate = dest_dir.join(only);
        if candidate.is_dir() {
            return Ok(candidate);
        }
    }
    Ok(dest_dir.to_path_buf())
}

fn validate_relative_path(rel: &Path) -> Result<PathBuf, UpdaterError> {
    let mut clean = PathBuf::new();
    for comp in rel.components() {
        match comp {
            Component::CurDir => {}
            Component::Normal(part) => clean.push(part),
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => {
                return Err(UpdaterError::InvalidArchive(format!(
                    "refusing archive path '{}'",
                    rel.display()
                )));
            }
        }
    }
    if clean.as_os_str().is_empty() {
        return Err(UpdaterError::InvalidArchive(format!(
            "refusing empty archive path '{}'",
            rel.display()
        )));
    }
    Ok(clean)
}

fn validate_symlink_stays_inside(entry_rel: &Path, target: &Path) -> Result<(), UpdaterError> {
    if target.is_absolute() {
        return Err(UpdaterError::InvalidArchive(format!(
            "refusing absolute symlink '{}' -> '{}'",
            entry_rel.display(),
            target.display()
        )));
    }
    let mut depth: isize = 0;
    if let Some(parent) = entry_rel.parent() {
        for comp in parent.components() {
            if matches!(comp, Component::Normal(_)) {
                depth = depth.saturating_add(1);
            }
        }
    }
    for comp in target.components() {
        match comp {
            Component::CurDir => {}
            Component::Normal(_) => depth = depth.saturating_add(1),
            Component::ParentDir => {
                depth = depth.saturating_sub(1);
                if depth < 0 {
                    return Err(UpdaterError::InvalidArchive(format!(
                        "refusing escaping symlink '{}' -> '{}'",
                        entry_rel.display(),
                        target.display()
                    )));
                }
            }
            Component::RootDir | Component::Prefix(_) => {
                return Err(UpdaterError::InvalidArchive(format!(
                    "refusing absolute symlink '{}' -> '{}'",
                    entry_rel.display(),
                    target.display()
                )));
            }
        }
    }
    Ok(())
}

fn create_symlink_entry(out_path: &Path, target: &Path) -> Result<(), UpdaterError> {
    if let Some(parent) = out_path.parent() {
        fs::create_dir_all(parent).map_err(|source| UpdaterError::Io {
            path: parent.to_path_buf(),
            source,
        })?;
    }
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(target, out_path).map_err(|source| UpdaterError::Io {
            path: out_path.to_path_buf(),
            source,
        })?;
        Ok(())
    }
    #[cfg(not(unix))]
    {
        let _ = (out_path, target);
        Err(UpdaterError::InvalidArchive(
            "symlinks in Linux tarballs cannot be unpacked on this platform".to_owned(),
        ))
    }
}

fn write_regular_entry<R: std::io::Read>(
    entry: &mut tar::Entry<'_, R>,
    out_path: &Path,
    mode: u32,
    mut total_unpacked: u64,
    max_unpacked_bytes: u64,
) -> Result<u64, UpdaterError> {
    if let Some(parent) = out_path.parent() {
        fs::create_dir_all(parent).map_err(|source| UpdaterError::Io {
            path: parent.to_path_buf(),
            source,
        })?;
    }
    let mut out = File::create(out_path).map_err(|source| UpdaterError::Io {
        path: out_path.to_path_buf(),
        source,
    })?;
    let mut buf = [0_u8; 16 * 1024];
    loop {
        let n = entry
            .read(&mut buf)
            .map_err(|err| UpdaterError::InvalidArchive(format!("extract file: {err}")))?;
        if n == 0 {
            break;
        }
        let n_u64 = u64::try_from(n).unwrap_or(u64::MAX);
        total_unpacked = total_unpacked
            .checked_add(n_u64)
            .ok_or_else(|| UpdaterError::InvalidArchive("unpacked size overflow".to_owned()))?;
        if total_unpacked > max_unpacked_bytes {
            return Err(UpdaterError::InvalidArchive(format!(
                "unpacked archive exceeds limit of {max_unpacked_bytes} bytes"
            )));
        }
        std::io::Write::write_all(&mut out, buf.get(..n).unwrap_or(&[])).map_err(|source| {
            UpdaterError::Io {
                path: out_path.to_path_buf(),
                source,
            }
        })?;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let safe_mode = if mode & 0o111 != 0 { 0o755 } else { 0o644 };
        fs::set_permissions(out_path, fs::Permissions::from_mode(safe_mode)).map_err(|source| {
            UpdaterError::Io {
                path: out_path.to_path_buf(),
                source,
            }
        })?;
    }
    #[cfg(not(unix))]
    let _ = mode;
    Ok(total_unpacked)
}
