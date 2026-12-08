use crate::{PlatformError, Rect};

#[derive(Debug, Clone, PartialEq)]
pub struct WindowInfo {
    pub id: String,
    pub app: String,
    pub title: String,
    pub pid: u32,
    pub bounds: Option<Rect>,
    pub focused: bool,
    pub minimized: bool,
    pub hidden: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InstalledApp {
    pub name: String,
    pub launch_id: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BrowserTab {
    pub id: String,
    pub browser: String,
    pub title: String,
    pub url: String,
    pub active: bool,
}

pub trait DesktopEnv: Send + Sync {
    fn windows(&self) -> Result<Vec<WindowInfo>, PlatformError>;

    fn focused_app(&self) -> Result<Option<String>, PlatformError>;

    fn installed_apps(&self) -> Result<Vec<InstalledApp>, PlatformError>;

    fn launch_app(&self, app: &InstalledApp) -> Result<(), PlatformError>;

    fn open_url(&self, url: &str) -> Result<(), PlatformError>;

    fn list_tabs(&self) -> Result<Vec<BrowserTab>, PlatformError>;

    fn switch_tab(&self, id: &str) -> Result<(), PlatformError>;
}
