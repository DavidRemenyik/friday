use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use friday_platform::{BrowserTab, DesktopEnv, InstalledApp, PlatformError, WindowInfo};

use crate::{Desktop, atspi_tabs, atspi_windows, hyprland, invalid};

pub(super) struct LinuxDesktop {
    desktop: Desktop,
}

impl LinuxDesktop {
    pub(super) const fn new(desktop: Desktop) -> Self {
        Self { desktop }
    }
}

impl DesktopEnv for LinuxDesktop {
    fn windows(&self) -> Result<Vec<WindowInfo>, PlatformError> {
        match self.desktop {
            Desktop::Hyprland => hyprland::hyprland_windows(),
            Desktop::Kde => atspi_windows::list_windows(),
        }
    }

    fn focused_app(&self) -> Result<Option<String>, PlatformError> {
        let windows = self.windows()?;
        Ok(windows.into_iter().find(|w| w.focused).map(|w| w.app))
    }

    fn installed_apps(&self) -> Result<Vec<InstalledApp>, PlatformError> {
        Ok(scan_desktop_entries(&desktop_dirs()))
    }

    fn launch_app(&self, app: &InstalledApp) -> Result<(), PlatformError> {
        let path = Path::new(&app.launch_id);
        if path.is_file() {
            if let Ok(mut child) = Command::new("gio")
                .args(["launch", &app.launch_id])
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
            {
                let _waited = child.wait();
                return Ok(());
            }
            if let Some(exec_line) = read_desktop_exec(path) {
                return spawn_exec_line(&exec_line);
            }
        }
        let stem = path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or(&app.launch_id);
        let status = Command::new("gtk-launch")
            .arg(stem)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map_err(|error| PlatformError::failed("launch app", error))?;
        if status.success() {
            Ok(())
        } else {
            Err(invalid("launch app", "could not start the desktop entry"))
        }
    }

    fn open_url(&self, url: &str) -> Result<(), PlatformError> {
        let trimmed = url.trim();
        if !trimmed.starts_with("http://") && !trimmed.starts_with("https://") {
            return Err(invalid(
                "open url",
                "URL must start with http:// or https://",
            ));
        }
        Command::new("xdg-open")
            .arg(trimmed)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|error| PlatformError::failed("open url", error))?;
        Ok(())
    }

    fn list_tabs(&self) -> Result<Vec<BrowserTab>, PlatformError> {
        atspi_tabs::list_browser_tabs()
    }

    fn switch_tab(&self, id: &str) -> Result<(), PlatformError> {
        atspi_tabs::switch_tab(id, self.desktop == Desktop::Hyprland)
    }
}

fn desktop_dirs() -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    if let Some(data_home) = std::env::var_os("XDG_DATA_HOME").filter(|v| !v.is_empty()) {
        dirs.push(PathBuf::from(data_home).join("applications"));
    } else if let Some(home) = std::env::var_os("HOME").filter(|v| !v.is_empty()) {
        dirs.push(PathBuf::from(&home).join(".local/share/applications"));
        dirs.push(PathBuf::from(home).join(".local/share/flatpak/exports/share/applications"));
    }
    if let Some(data_dirs) = std::env::var_os("XDG_DATA_DIRS").filter(|v| !v.is_empty()) {
        for dir in std::env::split_paths(&data_dirs) {
            dirs.push(dir.join("applications"));
        }
    } else {
        dirs.push(PathBuf::from("/usr/local/share/applications"));
        dirs.push(PathBuf::from("/usr/share/applications"));
        dirs.push(PathBuf::from("/var/lib/flatpak/exports/share/applications"));
    }
    dirs
}

fn scan_desktop_entries(dirs: &[PathBuf]) -> Vec<InstalledApp> {
    let mut seen: BTreeMap<String, InstalledApp> = BTreeMap::new();
    for dir in dirs {
        let Ok(entries) = fs::read_dir(dir) else {
            continue;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.extension().and_then(|s| s.to_str()) != Some("desktop") {
                continue;
            }
            let Some(app) = parse_desktop_file(&path) else {
                continue;
            };
            seen.entry(app.name.to_ascii_lowercase()).or_insert(app);
        }
    }
    seen.into_values().collect()
}

fn parse_desktop_file(path: &Path) -> Option<InstalledApp> {
    let content = fs::read_to_string(path).ok()?;
    let mut in_entry = false;
    let mut name: Option<String> = None;
    let mut exec = false;
    let mut app_type = false;
    let mut no_display = false;
    let mut hidden = false;
    for raw_line in content.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') {
            in_entry = line == "[Desktop Entry]";
            continue;
        }
        if !in_entry {
            continue;
        }
        if let Some((key, val)) = line.split_once('=') {
            match key.trim() {
                "Type" => app_type = val.trim() == "Application",
                "Name" if name.is_none() => name = Some(val.trim().to_owned()),
                "Exec" => exec = !val.trim().is_empty(),
                "NoDisplay" => no_display = val.trim().eq_ignore_ascii_case("true"),
                "Hidden" => hidden = val.trim().eq_ignore_ascii_case("true"),
                _ => {}
            }
        }
    }
    if !app_type || !exec || no_display || hidden {
        return None;
    }
    Some(InstalledApp {
        name: name?,
        launch_id: path.to_string_lossy().into_owned(),
    })
}

fn read_desktop_exec(path: &Path) -> Option<String> {
    let content = fs::read_to_string(path).ok()?;
    let mut in_entry = false;
    for raw_line in content.lines() {
        let line = raw_line.trim();
        if line.starts_with('[') {
            in_entry = line == "[Desktop Entry]";
            continue;
        }
        if in_entry
            && let Some((key, val)) = line.split_once('=')
            && key.trim() == "Exec"
        {
            return Some(val.trim().to_owned());
        }
    }
    None
}

fn spawn_exec_line(exec_line: &str) -> Result<(), PlatformError> {
    let parts: Vec<String> = exec_line
        .split_whitespace()
        .filter(|part| !part.starts_with('%'))
        .map(|part| part.trim_matches('"').to_owned())
        .filter(|part| !part.is_empty())
        .collect();
    let Some((program, args)) = parts.split_first() else {
        return Err(invalid("launch app", "desktop entry has empty Exec"));
    };
    Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|error| PlatformError::failed("launch app", error))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_valid_desktop_entry_and_skips_nodisplay() -> Result<(), Box<dyn std::error::Error>> {
        let dir = std::env::temp_dir().join(format!("friday-desktop-test-{}", std::process::id()));
        let _removed = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir)?;
        fs::write(
            dir.join("calc.desktop"),
            "[Desktop Entry]\nType=Application\nName=Calculator\nExec=gnome-calculator %U\n",
        )?;
        fs::write(
            dir.join("hidden.desktop"),
            "[Desktop Entry]\nType=Application\nName=Hidden\nExec=foo\nNoDisplay=true\n",
        )?;

        let apps = scan_desktop_entries(std::slice::from_ref(&dir));
        assert_eq!(apps.len(), 1);
        assert_eq!(apps.first().map(|a| a.name.as_str()), Some("Calculator"));
        let _cleaned = fs::remove_dir_all(&dir);
        Ok(())
    }
}
