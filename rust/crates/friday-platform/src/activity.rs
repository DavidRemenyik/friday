use crate::PlatformError;

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ForegroundSnapshot {
    pub app_id: String,
    pub app_name: String,
    pub pid: u32,
    pub window_id: String,
    pub title: String,
    pub url: String,
    pub content: String,
    pub focus_role: String,
    pub focus_label: String,
    pub focus_secure: bool,
    pub is_private: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct SessionActivity {
    pub unlocked: bool,
    pub idle_seconds: Option<f64>,
    pub display_kept_awake: bool,
}

pub trait ActivitySource: Send + Sync {
    fn session(&self) -> SessionActivity;

    fn foreground(&self) -> Result<Option<ForegroundSnapshot>, PlatformError>;
}
