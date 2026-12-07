use std::fs::{self, File};
use std::path::{Path, PathBuf};

use scopeguard::guard;

use crate::error::UpdaterError;

struct PlannedWrite {
    dest: PathBuf,
    staged: PathBuf,
}

struct SwappedEntry {
    dest: PathBuf,
    backup: Option<PathBuf>,
}

pub(crate) fn commit_atomic_swaps(
    payloads: &[(PathBuf, Vec<u8>, u32)],
) -> Result<(), UpdaterError> {
    let nonce = std::process::id();
    let mut planned = Vec::with_capacity(payloads.len());
    let mut staged_cleanup = guard(Vec::<PathBuf>::new(), |paths| {
        for p in paths {
            let _removed = fs::remove_file(p);
        }
    });

    for (idx, (dest, bytes, mode)) in payloads.iter().enumerate() {
        let Some(parent) = dest.parent() else {
            return Err(UpdaterError::InstallFailed {
                path: dest.clone(),
                message: "destination has no parent directory".to_owned(),
            });
        };
        fs::create_dir_all(parent).map_err(|source| UpdaterError::Io {
            path: parent.to_path_buf(),
            source,
        })?;
        let name = dest
            .file_name()
            .map_or_else(|| "file".to_owned(), |n| n.to_string_lossy().into_owned());
        let staged = parent.join(format!(".{name}.friday-new.{nonce}.{idx}"));
        write_staged_file(&staged, bytes, *mode)?;
        staged_cleanup.push(staged.clone());
        planned.push(PlannedWrite {
            dest: dest.clone(),
            staged,
        });
    }

    let mut rollback = guard(Vec::<SwappedEntry>::new(), |swapped| {
        for entry in swapped.into_iter().rev() {
            match entry.backup {
                Some(backup) => {
                    let _rm = fs::remove_file(&entry.dest);
                    let _restored = fs::rename(backup, entry.dest);
                }
                None => {
                    let _rm = fs::remove_file(entry.dest);
                }
            }
        }
    });

    for (idx, item) in planned.iter().enumerate() {
        let backup = if item.dest.exists() {
            if item.dest.is_dir() {
                return Err(UpdaterError::InstallFailed {
                    path: item.dest.clone(),
                    message: "destination path is a directory".to_owned(),
                });
            }
            let Some(parent) = item.dest.parent() else {
                return Err(UpdaterError::InstallFailed {
                    path: item.dest.clone(),
                    message: "destination has no parent directory".to_owned(),
                });
            };
            let name = item
                .dest
                .file_name()
                .map_or_else(|| "file".to_owned(), |n| n.to_string_lossy().into_owned());
            let backup_path = parent.join(format!(".{name}.friday-bak.{nonce}.{idx}"));
            fs::rename(&item.dest, &backup_path).map_err(|source| UpdaterError::Io {
                path: item.dest.clone(),
                source,
            })?;
            Some(backup_path)
        } else {
            None
        };

        if let Err(source) = fs::rename(&item.staged, &item.dest) {
            if let Some(ref backup_path) = backup {
                let _restored = fs::rename(backup_path, &item.dest);
            }
            return Err(UpdaterError::Io {
                path: item.dest.clone(),
                source,
            });
        }
        rollback.push(SwappedEntry {
            dest: item.dest.clone(),
            backup,
        });
    }

    let committed = scopeguard::ScopeGuard::into_inner(rollback);
    let _defused = scopeguard::ScopeGuard::into_inner(staged_cleanup);
    for entry in committed {
        if let Some(backup) = entry.backup {
            let _removed = fs::remove_file(backup);
        }
    }
    Ok(())
}

fn write_staged_file(path: &Path, bytes: &[u8], mode: u32) -> Result<(), UpdaterError> {
    let mut file = File::create(path).map_err(|source| UpdaterError::Io {
        path: path.to_path_buf(),
        source,
    })?;
    std::io::Write::write_all(&mut file, bytes).map_err(|source| UpdaterError::Io {
        path: path.to_path_buf(),
        source,
    })?;
    file.sync_all().map_err(|source| UpdaterError::Io {
        path: path.to_path_buf(),
        source,
    })?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(path, fs::Permissions::from_mode(mode)).map_err(|source| {
            UpdaterError::Io {
                path: path.to_path_buf(),
                source,
            }
        })?;
    }
    #[cfg(not(unix))]
    let _ = mode;
    Ok(())
}
