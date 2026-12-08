mod http;
mod issue;
mod read;
pub mod selftest;
mod selftest_mock;
mod selftest_ops;
pub mod types;

use std::fmt;
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};
use url::Url;

use crate::account::auth::{Clock, SystemClock, build_ordinary_http_client};
use crate::account::{BrowserOpener, SecretString};
use crate::connections::turns::{UnavailableBrowserOpener, UserTurns};
use crate::log::Log;
use crate::secrets::Secrets;

pub use http::read_cli_token;
pub use read::parse_ref;
pub use selftest::github_selftest;
pub use types::{
    CliTokenFuture, CliTokenProvider, DEFAULT_API_BASE, GitHubStatus, TOKEN_KEY, TOKEN_PAGE_URL,
    TokenSource,
};

use types::{CliTokenCache, GitHubState, PendingComment};

pub struct GitHub {
    pub(crate) secrets: Arc<Secrets>,
    pub(crate) turns: Arc<UserTurns>,
    pub(crate) clock: Arc<dyn Clock>,
    pub(crate) browser: Arc<dyn BrowserOpener>,
    pub(crate) http: reqwest::Client,
    pub(crate) api_base: String,
    pub(crate) cli_provider: CliTokenProvider,
    pub(crate) state: Mutex<GitHubState>,
}

impl fmt::Debug for GitHub {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("GitHub")
            .field("api_base", &self.api_base)
            .finish_non_exhaustive()
    }
}

impl GitHub {
    pub fn new(
        secrets: Arc<Secrets>,
        turns: Arc<UserTurns>,
        browser: Option<Arc<dyn BrowserOpener>>,
    ) -> Self {
        let http = build_ordinary_http_client().unwrap_or_else(|_| reqwest::Client::new());
        Self::with_config(
            secrets,
            turns,
            Arc::new(SystemClock),
            browser.unwrap_or_else(|| Arc::new(UnavailableBrowserOpener)),
            http,
            DEFAULT_API_BASE.to_owned(),
            Arc::new(|| Box::pin(read_cli_token())),
        )
    }

    pub fn with_config(
        secrets: Arc<Secrets>,
        turns: Arc<UserTurns>,
        clock: Arc<dyn Clock>,
        browser: Arc<dyn BrowserOpener>,
        http: reqwest::Client,
        api_base: String,
        cli_provider: CliTokenProvider,
    ) -> Self {
        Self {
            secrets,
            turns,
            clock,
            browser,
            http,
            api_base,
            cli_provider,
            state: Mutex::new(GitHubState::default()),
        }
    }

    pub async fn token(&self) -> Option<(SecretString, TokenSource)> {
        if let Some(saved) = self.secrets.read(TOKEN_KEY)
            && !saved.expose().is_empty()
        {
            return Some((saved, TokenSource::Keychain));
        }
        let cached = self
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .cli_cached
            .clone();
        let cli_val = match cached {
            CliTokenCache::Cached(existing) => existing,
            CliTokenCache::Unread => {
                let fetched = (self.cli_provider)().await;
                self.state
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .cli_cached = CliTokenCache::Cached(fetched.clone());
                fetched
            }
        };
        cli_val
            .filter(|s| !s.expose().is_empty())
            .map(|s| (s, TokenSource::Cli))
    }

    pub async fn status(&self) -> GitHubStatus {
        self.secrets.reload();
        self.reset_cache();
        let Some((_, source)) = self.token().await else {
            return GitHubStatus {
                login: None,
                source: None,
                error: None,
            };
        };
        match self.user().await {
            Ok(login) => GitHubStatus {
                login: Some(login),
                source: Some(source),
                error: None,
            },
            Err(err) => GitHubStatus {
                login: None,
                source: Some(source),
                error: Some(err.message),
            },
        }
    }

    pub async fn save(&self, raw_token: &str) -> Option<String> {
        let token = raw_token.trim();
        if token.is_empty() {
            self.secrets.write(TOKEN_KEY, "");
            self.clear_login();
            return None;
        }
        let previous = self
            .secrets
            .read(TOKEN_KEY)
            .map(|s| s.expose().to_owned())
            .unwrap_or_default();
        self.secrets.write(TOKEN_KEY, token);
        self.clear_login();
        match self.user().await {
            Ok(user) => {
                Log::write(&format!("github: connected as {user}"));
                None
            }
            Err(err) => {
                self.secrets.write(TOKEN_KEY, &previous);
                self.clear_login();
                Some(format!("GitHub refused the token: {err}"))
            }
        }
    }

    pub fn disconnect(&self) {
        self.secrets.write(TOKEN_KEY, "");
        self.clear_login();
        Log::write("github: disconnected");
    }

    pub async fn run(&self, name: &str, args: &Value) -> Value {
        if name == "github_connect" {
            return self.connect().await;
        }
        if self.token().await.is_none() {
            return json!({
                "error": "GitHub isn't connected. Offer to connect it (github_connect)."
            });
        }
        let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("").trim();
        let outcome = match name {
            "github_inbox" => {
                self.inbox(args.get("all").and_then(Value::as_bool).unwrap_or(false))
                    .await
            }
            "github_my_work" => self.my_work().await,
            "github_search" => self.search(text("query"), text("kind")).await,
            "github_read" => self.read(text("ref")).await,
            _ => self.comment(text("ref"), text("text")).await,
        };
        match outcome {
            Ok(val) => val,
            Err(err) => json!({ "error": format!("GitHub: {err}") }),
        }
    }

    pub async fn connect(&self) -> Value {
        self.reset_cache();
        if let Some((_, source)) = self.token().await {
            return match self.user().await {
                Ok(user) => {
                    let suffix = if source == TokenSource::Cli {
                        " through the GitHub CLI sign-in"
                    } else {
                        ""
                    };
                    json!({ "done": format!("GitHub is connected as {user}{suffix}.") })
                }
                Err(err) => json!({
                    "error": format!(
                        "A GitHub token is there but GitHub refused it: {err}. Ask the user to paste a new token in Dashboard → Connections."
                    )
                }),
            };
        }
        let Ok(url) = Url::parse(TOKEN_PAGE_URL) else {
            return json!({ "error": "Invalid GitHub token URL." });
        };
        if let Err(err) = self.browser.open_url(&url) {
            return json!({ "error": format!("Could not open GitHub's token page: {err}") });
        }
        json!({
            "done": "Opened GitHub's token page.",
            "next": "Tell the user to make a token (read access to notifications, issues and pull requests; write to issues and pull requests only if they want Friday to comment) and paste it in Dashboard → Connections → GitHub. Running gh auth login in Terminal works too.",
        })
    }

    fn reset_cache(&self) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.cli_cached = CliTokenCache::Unread;
        guard.login = None;
    }

    fn clear_login(&self) {
        self.state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .login = None;
    }
}
