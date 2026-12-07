use crate::paths::{APP_NAME, InstallLayout};
use crate::win::SetupError;
use std::fs;
use std::io::ErrorKind;
use windows::Win32::System::Com::{
    CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED, CoCreateInstance, CoInitializeEx,
    CoUninitialize, IPersistFile,
};
use windows::Win32::UI::Shell::{IShellLinkW, ShellLink};
use windows::core::{HSTRING, Interface, PCWSTR};

struct ComGuard(bool);

impl Drop for ComGuard {
    fn drop(&mut self) {
        if self.0 {
            // SAFETY: `CoInitializeEx` succeeded on this thread and has not been uninitialized.
            unsafe { CoUninitialize() };
        }
    }
}

pub fn create_start_menu_shortcut(layout: &InstallLayout) -> Result<(), SetupError> {
    if let Some(parent) = layout.start_menu_shortcut.parent() {
        fs::create_dir_all(parent)
            .map_err(|err| SetupError::Registration(format!("Start Menu folder: {err}")))?;
    }

    // SAFETY: `CoInitializeEx` initializes COM for the current thread with standard STA flags.
    let hr = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
    let _com = ComGuard(hr.is_ok());

    // SAFETY: `ShellLink` CLSID implements `IShellLinkW` as an in-process COM server.
    let link: IShellLinkW = unsafe { CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER) }
        .map_err(|err| SetupError::Registration(format!("create ShellLink: {err}")))?;

    let target = HSTRING::from(layout.app_exe.as_os_str());
    let work_dir = HSTRING::from(layout.install_dir.as_os_str());
    let icon = HSTRING::from(layout.icon_file.as_os_str());
    let desc = HSTRING::from(APP_NAME);
    let lnk_path = HSTRING::from(layout.start_menu_shortcut.as_os_str());

    // SAFETY: `target` is a valid NUL-terminated UTF-16 string for the duration of the call.
    unsafe { link.SetPath(PCWSTR(target.as_ptr())) }
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: `work_dir` is a valid NUL-terminated UTF-16 string.
    unsafe { link.SetWorkingDirectory(PCWSTR(work_dir.as_ptr())) }
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: `icon` is a valid NUL-terminated UTF-16 string.
    unsafe { link.SetIconLocation(PCWSTR(icon.as_ptr()), 0) }
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: `desc` is a valid NUL-terminated UTF-16 string.
    unsafe { link.SetDescription(PCWSTR(desc.as_ptr())) }
        .map_err(|err| SetupError::Registration(err.to_string()))?;

    let persist: IPersistFile = link
        .cast()
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: `lnk_path` is a valid NUL-terminated UTF-16 path.
    unsafe { persist.Save(PCWSTR(lnk_path.as_ptr()), true) }
        .map_err(|err| SetupError::Registration(format!("save shortcut: {err}")))?;

    Ok(())
}

pub fn remove_start_menu_shortcut(layout: &InstallLayout) -> Result<(), SetupError> {
    match fs::remove_file(&layout.start_menu_shortcut) {
        Ok(()) => Ok(()),
        Err(err) if err.kind() == ErrorKind::NotFound => Ok(()),
        Err(err) => Err(SetupError::Registration(format!("remove shortcut: {err}"))),
    }
}
