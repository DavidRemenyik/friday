use std::time::Duration;

use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use serde_json::{Value, json};
use sha2::{Digest as _, Sha256};
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::TcpListener;
use url::Url;

use crate::account::SecretString;
use crate::log::Log;

use super::GoogleCalendar;
use super::types::{ACCOUNTS_KEY, CalendarClient, PERSONAL_DOMAIN, REFRESH_KEY, SCOPE, scoped};

const CALLBACK_TIMEOUT: Duration = Duration::from_secs(180);
const PKCE_CHARS: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~";

impl GoogleCalendar {
    pub async fn connect(&self, account: Option<&str>, domain: Option<&str>) -> Value {
        self.secrets.reload();
        let signed_in = self.accounts();
        let workspace = account
            .map(Self::domain)
            .or_else(|| domain.map(str::to_lowercase))
            .or_else(|| {
                let open: Vec<String> = self
                    .client_domains()
                    .into_iter()
                    .filter(|d| !signed_in.iter().any(|acc| Self::domain(acc) == *d))
                    .collect();
                (open.len() == 1).then(|| open.into_iter().next()).flatten()
            });
        let Some(client) = self.client_for(workspace.as_deref().unwrap_or("")) else {
            let suffix = workspace
                .as_deref()
                .map_or_else(String::new, |d| format!(" for {d}"));
            return json!({
                "error": format!(
                    "Friday has no Google sign-in client{suffix} yet. Set one up first: Friday --set-google-client <downloaded client file> <Workspace domain, or gmail.com>."
                )
            });
        };
        self.run_oauth_flow(account, workspace.as_deref(), &client)
            .await
    }

    async fn run_oauth_flow(
        &self,
        account: Option<&str>,
        workspace: Option<&str>,
        client: &CalendarClient,
    ) -> Value {
        let Ok(verifier) = random_unreserved(64) else {
            return json!({ "error": "Could not generate sign-in verifier." });
        };
        let Ok(state) = random_unreserved(24) else {
            return json!({ "error": "Could not generate sign-in state." });
        };
        let challenge = URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()));
        let Ok(listener) = TcpListener::bind("127.0.0.1:0").await else {
            return json!({ "error": "Could not listen for Google's reply on this computer." });
        };
        let Ok(addr) = listener.local_addr() else {
            return json!({ "error": "Could not listen for Google's reply on this computer." });
        };
        let redirect = format!("http://127.0.0.1:{}", addr.port());
        let Ok(mut link) = Url::parse(&self.endpoints.auth_url) else {
            return json!({ "error": "Invalid Google OAuth URL." });
        };
        {
            let mut pairs = link.query_pairs_mut();
            pairs
                .append_pair("client_id", &client.id)
                .append_pair("redirect_uri", &redirect)
                .append_pair("response_type", "code")
                .append_pair("scope", SCOPE)
                .append_pair("code_challenge", &challenge)
                .append_pair("code_challenge_method", "S256")
                .append_pair("access_type", "offline")
                .append_pair("prompt", "consent")
                .append_pair("state", &state);
            if let Some(hint) = account {
                pairs.append_pair("login_hint", hint);
            }
            if let Some(hd) = workspace
                && hd != PERSONAL_DOMAIN
            {
                pairs.append_pair("hd", hd);
            }
        }
        let timeout = self.oauth_timeout.unwrap_or(CALLBACK_TIMEOUT);
        let code_task = tokio::spawn(wait_for_oauth_code(listener, state, timeout));
        if let Err(err) = self.browser.open_url(&link) {
            code_task.abort();
            return json!({ "error": format!("Could not open browser for Google sign-in: {err}") });
        }
        let Ok(Some(code)) = code_task.await else {
            return json!({ "error": "Google sign-in didn't finish within 3 minutes." });
        };
        self.finish_oauth_exchange(&code, &verifier, &redirect, client)
            .await
    }

    async fn finish_oauth_exchange(
        &self,
        code: &str,
        verifier: &str,
        redirect: &str,
        client: &CalendarClient,
    ) -> Value {
        let reply = match self
            .post_token(&[
                ("grant_type", "authorization_code"),
                ("code", code),
                ("code_verifier", verifier),
                ("client_id", &client.id),
                ("client_secret", client.secret.expose()),
                ("redirect_uri", redirect),
            ])
            .await
        {
            Ok(reply) => reply,
            Err(err) => return json!({ "error": format!("Google sign-in failed: {err}") }),
        };
        let Some(refresh) = reply.get("refresh_token").and_then(Value::as_str) else {
            let detail = reply
                .get("error_description")
                .or_else(|| reply.get("error"))
                .and_then(Value::as_str)
                .unwrap_or("unknown");
            return json!({
                "error": format!("Google didn't return a lasting sign-in: {detail}")
            });
        };
        let Some(token) = reply.get("access_token").and_then(Value::as_str) else {
            return json!({ "error": "Google didn't return a lasting sign-in: missing access_token" });
        };
        let probe = match self
            .raw_request(token, "GET", "events", &[("maxResults", "1")], None)
            .await
        {
            Ok(val) => val,
            Err(err) => return json!({ "error": format!("Google sign-in failed: {err}") }),
        };
        let email = probe
            .get("summary")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_lowercase();
        if !email.contains('@') {
            return json!({
                "error": "Signed in, but Google didn't say which calendar it is. Try again."
            });
        }
        self.secrets.write(&scoped(REFRESH_KEY, &email), refresh);
        let mut all = self.names(ACCOUNTS_KEY);
        all.push(email.clone());
        self.set_names(ACCOUNTS_KEY, &all);
        let expires_in = reply
            .get("expires_in")
            .and_then(Value::as_i64)
            .unwrap_or(3000);
        self.cache_access_token(&email, SecretString::new(token), expires_in);
        Log::write(&format!("google-calendar: connected {email}"));
        json!({ "done": format!("Google Calendar {email} is connected.") })
    }
}

async fn wait_for_oauth_code(
    listener: TcpListener,
    expected_state: String,
    timeout: Duration,
) -> Option<String> {
    let work = async {
        loop {
            let Ok((mut stream, _)) = listener.accept().await else {
                return None;
            };
            let mut buf = vec![0u8; 8192];
            let Ok(n) = stream.read(&mut buf).await else {
                continue;
            };
            let req = String::from_utf8_lossy(buf.get(..n).unwrap_or_default());
            let target = req
                .lines()
                .next()
                .and_then(|line| line.split_whitespace().nth(1))
                .unwrap_or("");
            let parsed = Url::parse(&format!("http://127.0.0.1{target}")).ok();
            let code = parsed
                .as_ref()
                .and_then(|u| u.query_pairs().find(|(k, _)| k == "code"))
                .map(|(_, v)| v.into_owned());
            let state = parsed
                .as_ref()
                .and_then(|u| u.query_pairs().find(|(k, _)| k == "state"))
                .map(|(_, v)| v.into_owned());
            let has_error = parsed
                .as_ref()
                .is_some_and(|u| u.query_pairs().any(|(k, _)| k == "error"));
            let ok = code.is_some() && state.as_deref() == Some(expected_state.as_str());
            let page = if ok {
                "Friday is connected to Google Calendar. You can close this tab."
            } else {
                "Friday's Google sign-in didn't finish. You can close this tab and try again."
            };
            let reply = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{page}",
                page.len()
            );
            let _written = stream.write_all(reply.as_bytes()).await;
            if ok {
                return code;
            }
            if has_error {
                return None;
            }
        }
    };
    tokio::time::timeout(timeout, work).await.ok().flatten()
}

fn random_unreserved(count: usize) -> Result<String, ()> {
    let mut bytes = vec![0u8; count];
    getrandom::fill(&mut bytes).map_err(|_| ())?;
    let mut out = String::with_capacity(count);
    for b in bytes {
        let idx = usize::from(b) % PKCE_CHARS.len();
        if let Some(&ch) = PKCE_CHARS.get(idx) {
            out.push(char::from(ch));
        }
    }
    Ok(out)
}
