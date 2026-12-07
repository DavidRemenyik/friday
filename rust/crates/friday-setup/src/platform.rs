use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Platform {
    Mac,
    Windows,
    Linux,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlatformProfile {
    pub machine: &'static str,
    pub os_name: &'static str,
    pub shell_name: &'static str,
    pub browsers: &'static str,
    pub browser_or: &'static str,
    pub example_apps: &'static str,
    pub undo_shortcut: &'static str,
    pub example_shortcuts: &'static str,
    pub projects_dir: &'static str,
    pub talk_key: &'static str,
    pub chrome_surface: &'static str,
}

impl Platform {
    pub const fn profile(self) -> PlatformProfile {
        match self {
            Self::Mac => PlatformProfile {
                machine: "Mac",
                os_name: "macOS",
                shell_name: "zsh",
                browsers: "Safari and Google Chrome",
                browser_or: "Safari or Google Chrome",
                example_apps: "Safari or chrome",
                undo_shortcut: "Cmd+Z",
                example_shortcuts: "cmd+n, cmd+shift+p",
                projects_dir: "~/projects",
                talk_key: "right Option",
                chrome_surface: "menu bar and notch",
            },
            Self::Windows => PlatformProfile {
                machine: "PC",
                os_name: "Windows",
                shell_name: "PowerShell",
                browsers: "Microsoft Edge and Google Chrome",
                browser_or: "Microsoft Edge or Google Chrome",
                example_apps: "Edge or chrome",
                undo_shortcut: "Ctrl+Z",
                example_shortcuts: "ctrl+n, ctrl+shift+p",
                projects_dir: "%USERPROFILE%\\projects",
                talk_key: "right Ctrl",
                chrome_surface: "small island at the top of the screen and system tray",
            },
            Self::Linux => PlatformProfile {
                machine: "computer",
                os_name: "Linux",
                shell_name: "bash",
                browsers: "Firefox and Google Chrome",
                browser_or: "Firefox or Google Chrome",
                example_apps: "Firefox or chrome",
                undo_shortcut: "Ctrl+Z",
                example_shortcuts: "ctrl+n, ctrl+shift+p",
                projects_dir: "~/projects",
                talk_key: "right Ctrl",
                chrome_surface: "small island at the top of the screen and system tray",
            },
        }
    }
}
