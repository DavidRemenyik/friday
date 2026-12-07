use std::io;
use std::path::Path;

use tempfile::NamedTempFile;

#[cfg(windows)]
#[path = "permissions_windows.rs"]
mod windows_acl;

#[cfg(windows)]
pub use windows_acl::{WindowsDaclInfo, current_user_sid, inspect_owner_only_dacl};

#[cfg(unix)]
pub fn create_restricted_temp(dir: &Path) -> io::Result<NamedTempFile> {
    use std::fs::Permissions;
    use std::os::unix::fs::PermissionsExt as _;

    let tmp = tempfile::Builder::new()
        .prefix(".account-")
        .suffix(".tmp")
        .permissions(Permissions::from_mode(0o600))
        .tempfile_in(dir)?;
    tmp.as_file()
        .set_permissions(Permissions::from_mode(0o600))?;
    Ok(tmp)
}

#[cfg(unix)]
pub fn ensure_owner_only(path: &Path) -> io::Result<()> {
    use std::fs::{self, Permissions};
    use std::os::unix::fs::PermissionsExt as _;

    fs::set_permissions(path, Permissions::from_mode(0o600))
}

#[cfg(windows)]
pub fn create_restricted_temp(dir: &Path) -> io::Result<NamedTempFile> {
    let tmp = tempfile::Builder::new()
        .prefix(".account-")
        .suffix(".tmp")
        .tempfile_in(dir)?;
    windows_acl::restrict_to_current_user(tmp.path())?;
    Ok(tmp)
}

#[cfg(windows)]
pub fn ensure_owner_only(path: &Path) -> io::Result<()> {
    windows_acl::restrict_to_current_user(path)
}
