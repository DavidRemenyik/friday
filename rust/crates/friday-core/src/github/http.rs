use std::path::Path;
use std::sync::PoisonError;
use std::time::Duration;

use serde_json::{Value, json};
use tokio::process::Command;
use url::Url;

use crate::account::SecretString;
use crate::error::FridayError;

use super::GitHub;

const GITHUB_TIMEOUT: Duration = Duration::from_secs(20);
const GH_CLI_TIMEOUT: Duration = Duration::from_secs(5);
const API_VERSION: &str = "2022-11-28";

impl GitHub {
    pub(crate) async fn user(&self) -> Result<String, FridayError> {
        if let Some(existing) = self
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .login
            .clone()
        {
            return Ok(existing);
        }
        let me = self.get_obj("user", &[]).await?;
        let name = me
            .get("login")
            .and_then(Value::as_str)
            .ok_or_else(|| FridayError::new("GitHub didn't say who the token belongs to"))?
            .to_owned();
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.login = Some(name.clone());
        Ok(name)
    }

    pub(super) async fn get_obj(
        &self,
        path: &str,
        query: &[(&str, &str)],
    ) -> Result<Value, FridayError> {
        let value = self.request("GET", path, query, None).await?;
        if value.is_object() {
            Ok(value)
        } else {
            Err(FridayError::new("unexpected reply"))
        }
    }

    pub(super) async fn get_list(
        &self,
        path: &str,
        query: &[(&str, &str)],
    ) -> Result<Vec<Value>, FridayError> {
        let value = self.request("GET", path, query, None).await?;
        match value {
            Value::Array(items) => Ok(items),
            _ => Err(FridayError::new("unexpected reply")),
        }
    }

    pub(super) async fn send(
        &self,
        method: &str,
        path: &str,
        body: &Value,
    ) -> Result<Value, FridayError> {
        let val = self.request(method, path, &[], Some(body)).await?;
        Ok(if val.is_object() { val } else { json!({}) })
    }

    async fn request(
        &self,
        method: &str,
        path: &str,
        query: &[(&str, &str)],
        body: Option<&Value>,
    ) -> Result<Value, FridayError> {
        let Some((token, _)) = self.token().await else {
            return Err(FridayError::new("GitHub isn't connected"));
        };
        let base = self.api_base.trim_end_matches('/');
        let mut url = Url::parse(&format!("{base}/{}", path.trim_start_matches('/')))
            .map_err(|err| FridayError::new(err.to_string()))?;
        if !query.is_empty() {
            let mut pairs = url.query_pairs_mut();
            for (k, v) in query {
                pairs.append_pair(k, v);
            }
        }
        let parsed_method = reqwest::Method::from_bytes(method.as_bytes())
            .map_err(|err| FridayError::new(err.to_string()))?;
        let mut req = self
            .http
            .request(parsed_method, url)
            .timeout(GITHUB_TIMEOUT)
            .header("Authorization", format!("Bearer {}", token.expose()))
            .header("Accept", "application/vnd.github+json")
            .header("X-GitHub-Api-Version", API_VERSION)
            .header("User-Agent", "Friday");
        if let Some(payload) = body {
            req = req
                .header("Content-Type", "application/json")
                .body(payload.to_string());
        }
        let resp = req
            .send()
            .await
            .map_err(|err| FridayError::new(err.to_string()))?;
        let code = resp.status().as_u16();
        let bytes = resp
            .bytes()
            .await
            .map_err(|err| FridayError::new(err.to_string()))?;
        if !(200..300).contains(&code) {
            let message = serde_json::from_slice::<Value>(&bytes)
                .ok()
                .and_then(|v| v.get("message").and_then(Value::as_str).map(str::to_owned))
                .unwrap_or_else(|| format!("HTTP {code}"));
            return Err(match code {
                401 => FridayError::with_status(
                    format!("the token was refused ({message}); reconnect GitHub"),
                    code,
                ),
                403 if message.to_lowercase().contains("rate limit") => {
                    FridayError::with_status("rate limited, try again in a few minutes", code)
                }
                403 | 404 => FridayError::with_status(
                    format!("{message}: it doesn't exist or the token can't see it"),
                    code,
                ),
                _ => FridayError::with_status(message, code),
            });
        }
        if bytes.is_empty() {
            return Ok(json!({}));
        }
        serde_json::from_slice(&bytes).map_err(|err| FridayError::new(err.to_string()))
    }
}

pub async fn read_cli_token() -> Option<SecretString> {
    let gh = find_gh_executable()?;
    let mut cmd = Command::new(gh);
    cmd.args(["auth", "token", "--hostname", "github.com"]);
    cmd.kill_on_drop(true);
    let output = tokio::time::timeout(GH_CLI_TIMEOUT, cmd.output())
        .await
        .ok()?
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let token = String::from_utf8_lossy(&output.stdout).trim().to_owned();
    (!token.is_empty()).then(|| SecretString::new(token))
}

fn find_gh_executable() -> Option<String> {
    #[cfg(windows)]
    let candidates: &[&str] = &["gh.exe", r"C:\Program Files\GitHub CLI\gh.exe"];
    #[cfg(not(windows))]
    let candidates: &[&str] = &[
        "/opt/homebrew/bin/gh",
        "/usr/local/bin/gh",
        "/usr/bin/gh",
        "gh",
    ];

    for candidate in candidates {
        if candidate.contains('/') || candidate.contains('\\') {
            if Path::new(candidate).is_file() {
                return Some((*candidate).to_owned());
            }
        } else {
            return Some((*candidate).to_owned());
        }
    }
    None
}
