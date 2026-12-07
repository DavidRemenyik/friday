use crate::paths::{
    InstallLayout, RUN_REG_KEY, RUN_VALUE_NAME, RegistryValues, UNINSTALL_REG_KEY,
    URL_PROTOCOL_CMD_KEY, URL_PROTOCOL_ICON_KEY, URL_PROTOCOL_KEY, parse_launch_at_login,
};
use crate::win::SetupError;
use std::fs;
use std::io::ErrorKind;
use winreg::RegKey;
use winreg::enums::{HKEY_CURRENT_USER, KEY_READ, KEY_WRITE};

pub fn installed_version() -> Option<String> {
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    let key = hkcu
        .open_subkey_with_flags(UNINSTALL_REG_KEY, KEY_READ)
        .ok()?;
    key.get_value::<String, _>("DisplayVersion").ok()
}

pub fn write_install_entries(
    layout: &InstallLayout,
    values: &RegistryValues,
) -> Result<(), SetupError> {
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);

    let (arp, _) = hkcu
        .create_subkey(UNINSTALL_REG_KEY)
        .map_err(|err| SetupError::Registration(format!("uninstall key: {err}")))?;
    arp.set_value("DisplayName", &values.display_name)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("DisplayVersion", &values.display_version)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("Publisher", &values.publisher)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("InstallLocation", &values.install_location)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("DisplayIcon", &values.display_icon)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("UninstallString", &values.uninstall_string)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("QuietUninstallString", &values.quiet_uninstall_string)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("NoModify", &1_u32)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("NoRepair", &1_u32)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    arp.set_value("EstimatedSize", &values.estimated_size_kb)
        .map_err(|err| SetupError::Registration(err.to_string()))?;

    let should_autostart =
        fs::read_to_string(&layout.settings_file).map_or(true, |text| parse_launch_at_login(&text));
    let (run_key, _) = hkcu
        .create_subkey(RUN_REG_KEY)
        .map_err(|err| SetupError::Registration(format!("Run key: {err}")))?;
    if should_autostart {
        run_key
            .set_value(RUN_VALUE_NAME, &values.run_command)
            .map_err(|err| SetupError::Registration(err.to_string()))?;
    } else if let Err(err) = run_key.delete_value(RUN_VALUE_NAME)
        && err.kind() != ErrorKind::NotFound
    {
        return Err(SetupError::Registration(err.to_string()));
    }

    let (proto, _) = hkcu
        .create_subkey(URL_PROTOCOL_KEY)
        .map_err(|err| SetupError::Registration(format!("friday:// key: {err}")))?;
    proto
        .set_value("", &"URL:Friday Protocol")
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    proto
        .set_value("URL Protocol", &"")
        .map_err(|err| SetupError::Registration(err.to_string()))?;

    let (icon_key, _) = hkcu
        .create_subkey(URL_PROTOCOL_ICON_KEY)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    icon_key
        .set_value("", &values.display_icon)
        .map_err(|err| SetupError::Registration(err.to_string()))?;

    let (cmd_key, _) = hkcu
        .create_subkey(URL_PROTOCOL_CMD_KEY)
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    cmd_key
        .set_value("", &values.protocol_command)
        .map_err(|err| SetupError::Registration(err.to_string()))?;

    Ok(())
}

pub fn remove_install_entries() -> Result<(), SetupError> {
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);

    if let Ok(run_key) = hkcu.open_subkey_with_flags(RUN_REG_KEY, KEY_WRITE)
        && let Err(err) = run_key.delete_value(RUN_VALUE_NAME)
        && err.kind() != ErrorKind::NotFound
    {
        return Err(SetupError::Registration(err.to_string()));
    }

    delete_tree_if_present(&hkcu, UNINSTALL_REG_KEY)?;
    delete_tree_if_present(&hkcu, URL_PROTOCOL_KEY)?;
    Ok(())
}

fn delete_tree_if_present(root: &RegKey, subkey: &str) -> Result<(), SetupError> {
    match root.delete_subkey_all(subkey) {
        Ok(()) => Ok(()),
        Err(err) if err.kind() == ErrorKind::NotFound => Ok(()),
        Err(err) => Err(SetupError::Registration(format!("{subkey}: {err}"))),
    }
}
