use std::fs;
use std::io::Write as _;
use std::path::{Path, PathBuf};

use tempfile::NamedTempFile;

use crate::home::FridayHome;
use crate::log::Log;

use super::error::PluginError;
use super::index::InstalledPlugin;
use super::validate::validate_safe_segment;

pub fn plugins_folder(home: &FridayHome) -> PathBuf {
    home.join("plugins")
}

pub fn plugins_file(home: &FridayHome) -> PathBuf {
    plugins_folder(home).join("plugins.json")
}

pub fn library_path(home: &FridayHome, id: &str, version: &str) -> Result<PathBuf, PluginError> {
    validate_safe_segment(id)?;
    validate_safe_segment(version)?;
    let ext = std::env::consts::DLL_EXTENSION;
    Ok(plugins_folder(home).join(format!("{id}-{version}.{ext}")))
}

pub fn read_installed(home: &FridayHome) -> Vec<InstalledPlugin> {
    let path = plugins_file(home);
    let Ok(bytes) = fs::read(&path) else {
        return Vec::new();
    };
    serde_json::from_slice(&bytes).unwrap_or_default()
}

pub fn write_installed_atomic(
    home: &FridayHome,
    installed: &[InstalledPlugin],
) -> Result<(), PluginError> {
    let folder = plugins_folder(home);
    fs::create_dir_all(&folder).map_err(|source| PluginError::Io {
        path: folder.clone(),
        source,
    })?;
    let path = plugins_file(home);
    let bytes = serde_json::to_vec_pretty(installed).map_err(|source| PluginError::Json {
        path: path.clone(),
        source,
    })?;
    write_bytes_atomic(&folder, &path, &bytes)
}

pub fn write_library_atomic(
    home: &FridayHome,
    path: &Path,
    bytes: &[u8],
) -> Result<(), PluginError> {
    let folder = plugins_folder(home);
    fs::create_dir_all(&folder).map_err(|source| PluginError::Io {
        path: folder.clone(),
        source,
    })?;
    write_bytes_atomic(&folder, path, bytes)
}

pub fn remove_file_best_effort(path: &Path) {
    if let Err(err) = fs::remove_file(path)
        && err.kind() != std::io::ErrorKind::NotFound
    {
        Log::write(&format!(
            "plugins: could not remove {}: {err}",
            path.display()
        ));
    }
}

fn write_bytes_atomic(folder: &Path, target: &Path, bytes: &[u8]) -> Result<(), PluginError> {
    let mut tmp = NamedTempFile::new_in(folder).map_err(|source| PluginError::Io {
        path: folder.to_path_buf(),
        source,
    })?;
    tmp.write_all(bytes).map_err(|source| PluginError::Io {
        path: target.to_path_buf(),
        source,
    })?;
    tmp.as_file().sync_all().map_err(|source| PluginError::Io {
        path: target.to_path_buf(),
        source,
    })?;
    tmp.persist(target).map_err(|err| PluginError::Io {
        path: target.to_path_buf(),
        source: err.error,
    })?;
    Ok(())
}
