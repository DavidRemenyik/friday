use std::future::Future;
use std::pin::Pin;
use std::time::SystemTime;

use crate::account::SecretString;

pub const TOKEN_KEY: &str = "github-token";
pub const DEFAULT_API_BASE: &str = "https://api.github.com";
pub const TOKEN_PAGE_URL: &str = "https://github.com/settings/personal-access-tokens/new";

pub type CliTokenFuture = Pin<Box<dyn Future<Output = Option<SecretString>> + Send>>;
pub type CliTokenProvider = Arc<dyn Fn() -> CliTokenFuture + Send + Sync>;

use std::sync::Arc;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TokenSource {
    Keychain,
    Cli,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GitHubStatus {
    pub login: Option<String>,
    pub source: Option<TokenSource>,
    pub error: Option<String>,
}

#[derive(Debug, Clone)]
pub(crate) struct PendingComment {
    pub(crate) fingerprint: String,
    pub(crate) at: SystemTime,
}

#[derive(Clone, Default)]
pub(crate) enum CliTokenCache {
    #[default]
    Unread,
    Cached(Option<SecretString>),
}

#[derive(Default)]
pub(crate) struct GitHubState {
    pub(crate) cli_cached: CliTokenCache,
    pub(crate) login: Option<String>,
    pub(crate) pending: Option<PendingComment>,
}
