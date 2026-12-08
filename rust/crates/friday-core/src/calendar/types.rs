use std::fmt;
use std::fs;
use std::path::Path;

use serde_json::Value;

use crate::account::SecretString;
use crate::secrets::Secrets;

pub const SCOPE: &str = "https://www.googleapis.com/auth/calendar.events";
pub const CLIENT_ID_KEY: &str = "google-client-id";
pub const CLIENT_SECRET_KEY: &str = "google-client-secret";
pub const REFRESH_KEY: &str = "google-calendar-refresh";
pub const ACCOUNTS_KEY: &str = "google-calendar-accounts";
pub const DOMAINS_KEY: &str = "google-client-domains";
pub const PERSONAL_DOMAIN: &str = "gmail.com";

pub const DEFAULT_API_BASE: &str = "https://www.googleapis.com/calendar/v3/calendars/primary";
pub const DEFAULT_TOKEN_URL: &str = "https://oauth2.googleapis.com/token";
pub const DEFAULT_REVOKE_URL: &str = "https://oauth2.googleapis.com/revoke";
pub const DEFAULT_AUTH_URL: &str = "https://accounts.google.com/o/oauth2/v2/auth";

pub fn scoped(key: &str, suffix: &str) -> String {
    format!("{key}:{suffix}")
}

pub fn csv(value: &str) -> Vec<String> {
    value
        .split(',')
        .map(|part| part.trim().to_lowercase())
        .filter(|part| !part.is_empty())
        .collect()
}

#[derive(Debug, Clone)]
pub struct CalendarEndpoints {
    pub api_base: String,
    pub token_url: String,
    pub revoke_url: String,
    pub auth_url: String,
}

impl Default for CalendarEndpoints {
    fn default() -> Self {
        Self {
            api_base: DEFAULT_API_BASE.to_owned(),
            token_url: DEFAULT_TOKEN_URL.to_owned(),
            revoke_url: DEFAULT_REVOKE_URL.to_owned(),
            auth_url: DEFAULT_AUTH_URL.to_owned(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CalendarRow {
    pub email: Option<String>,
    pub domain: Option<String>,
    pub connected: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LastEvent {
    pub id: String,
    pub title: String,
    pub account: String,
}

#[derive(Clone)]
pub struct CalendarClient {
    pub id: String,
    pub secret: SecretString,
}

impl fmt::Debug for CalendarClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CalendarClient")
            .field("id", &self.id)
            .field("secret", &self.secret)
            .finish()
    }
}

pub fn set_client(secrets: &Secrets, client_file: &Path, domain_arg: &str) -> i32 {
    let parsed = fs::read(client_file)
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok());
    let installed = parsed
        .as_ref()
        .and_then(|v| v.get("installed"))
        .and_then(Value::as_object);
    let client_id = installed
        .and_then(|m| m.get("client_id"))
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty());
    let Some(id) = client_id else {
        println!(
            "Give the Desktop client file from Google Cloud and the Workspace domain (or gmail.com), for example: client_secret_....json example.com"
        );
        return 2;
    };
    let domain = domain_arg
        .to_lowercase()
        .trim_matches(|c: char| c == '@' || c.is_whitespace())
        .to_owned();
    if !domain.contains('.') || domain.contains('@') {
        println!("The second argument is the Workspace domain, for example example.com");
        return 2;
    }
    let client_secret = installed
        .and_then(|m| m.get("client_secret"))
        .and_then(Value::as_str)
        .unwrap_or("");
    let mut domains: Vec<String> = secrets
        .read(DOMAINS_KEY)
        .map(|s| csv(s.expose()))
        .unwrap_or_default()
        .into_iter()
        .filter(|d| d != &domain)
        .collect();
    domains.push(domain.clone());
    let saved = secrets.write(&scoped(CLIENT_ID_KEY, &domain), id)
        && secrets.write(&scoped(CLIENT_SECRET_KEY, &domain), client_secret)
        && secrets.write(DOMAINS_KEY, &domains.join(","));
    if !saved {
        println!("Could not save secrets.");
        return 1;
    }
    println!("Saved the Google client for {domain}.");
    0
}

pub fn set_client_cli(secrets: &Secrets, args: &[String]) -> i32 {
    let (Some(file), Some(domain)) = (args.first(), args.get(1)) else {
        println!(
            "Give the Desktop client file from Google Cloud and the Workspace domain (or gmail.com), for example: client_secret_....json example.com"
        );
        return 2;
    };
    set_client(secrets, Path::new(file), domain)
}
