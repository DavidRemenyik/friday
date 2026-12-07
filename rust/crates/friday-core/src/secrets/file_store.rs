use std::fs;
use std::io::Write as _;
use std::path::{Path, PathBuf};

use friday_platform::{PlatformError, SecretStore};

use crate::account::permissions;

#[derive(Debug, Clone)]
pub struct FileSecretStore {
    dir: PathBuf,
}

impl FileSecretStore {
    pub fn new(dir: impl Into<PathBuf>) -> Self {
        Self { dir: dir.into() }
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    fn resolve_path(&self, name: &str) -> Result<PathBuf, PlatformError> {
        if name.is_empty()
            || name == "."
            || name == ".."
            || name.contains('/')
            || name.contains('\\')
            || name.contains('\0')
        {
            return Err(PlatformError::unsupported(
                "secret store",
                "invalid secret item name",
            ));
        }
        Ok(self.dir.join(format!("{name}.json")))
    }
}

impl SecretStore for FileSecretStore {
    fn read(&self, name: &str) -> Result<Option<Vec<u8>>, PlatformError> {
        let path = self.resolve_path(name)?;
        match fs::read(&path) {
            Ok(bytes) => Ok(Some(bytes)),
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(err) => Err(PlatformError::failed("secret read", err)),
        }
    }

    fn write(&self, name: &str, data: &[u8]) -> Result<(), PlatformError> {
        let path = self.resolve_path(name)?;
        fs::create_dir_all(&self.dir).map_err(|err| PlatformError::failed("secret write", err))?;
        let mut tmp = permissions::create_restricted_temp(&self.dir)
            .map_err(|err| PlatformError::failed("secret write", err))?;
        tmp.write_all(data)
            .map_err(|err| PlatformError::failed("secret write", err))?;
        tmp.as_file()
            .sync_all()
            .map_err(|err| PlatformError::failed("secret write", err))?;
        tmp.persist(&path)
            .map_err(|err| PlatformError::failed("secret write", err.error))?;
        permissions::ensure_owner_only(&path)
            .map_err(|err| PlatformError::failed("secret write", err))?;
        Ok(())
    }

    fn delete(&self, name: &str) -> Result<(), PlatformError> {
        let path = self.resolve_path(name)?;
        match fs::remove_file(&path) {
            Ok(()) => Ok(()),
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(err) => Err(PlatformError::failed("secret delete", err)),
        }
    }
}
