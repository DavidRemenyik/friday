pub mod authenticode;
pub mod install;
pub mod layered;
pub mod process;
pub mod registry;
pub mod shortcut;
pub mod uninstall;
pub mod webview2;
pub mod window;
pub mod window_app;

use crate::cli::ExitCode;
use crate::paths::InstallLayout;
use std::env;
use std::path::PathBuf;

#[derive(Debug, thiserror::Error)]
pub enum SetupError {
    #[error("could not read {0} environment variable")]
    MissingEnv(&'static str),
    #[error("{0}")]
    Checksum(#[from] crate::payload::ChecksumError),
    #[error("could not close the running Friday app: {0}")]
    CloseRunning(String),
    #[error("WebView2 setup failed: {0}")]
    WebView2(String),
    #[error("file operation failed: {0}")]
    Filesystem(String),
    #[error("Windows registration failed: {0}")]
    Registration(String),
    #[error("window error: {0}")]
    Window(String),
}

impl SetupError {
    pub const fn exit_code(&self) -> ExitCode {
        match self {
            Self::Checksum(_) => ExitCode::ChecksumMismatch,
            Self::CloseRunning(_) => ExitCode::RunningInstanceFailed,
            Self::WebView2(_) => ExitCode::WebView2Failed,
            Self::Filesystem(_) | Self::MissingEnv(_) => ExitCode::FilesystemError,
            Self::Registration(_) => ExitCode::RegistrationError,
            Self::Window(_) => ExitCode::GeneralError,
        }
    }
}

pub fn current_layout() -> Result<InstallLayout, SetupError> {
    let local = env::var_os("LOCALAPPDATA")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .ok_or(SetupError::MissingEnv("LOCALAPPDATA"))?;
    let roaming = env::var_os("APPDATA")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .ok_or(SetupError::MissingEnv("APPDATA"))?;
    Ok(InstallLayout::from_roots(&local, &roaming))
}
