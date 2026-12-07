use std::fmt;
use std::sync::Arc;
use std::time::{Duration, SystemTime};

use rustls::{ClientConfig, RootCertStore};
use serde::Deserialize;
use url::{Url, form_urlencoded};

use super::credentials::SecretString;
use super::error::AccountError;

pub const DEFAULT_TOKEN_ENDPOINT: &str = "https://securetoken.googleapis.com/v1/token";
pub const SIGN_IN_STATE_TTL: Duration = Duration::from_secs(30 * 60);
pub const TOKEN_REFRESH_MARGIN: Duration = Duration::from_secs(60);

const ORDINARY_CONNECT_TIMEOUT: Duration = Duration::from_secs(15);
const ORDINARY_REQUEST_TIMEOUT: Duration = Duration::from_secs(30);

pub trait Clock: Send + Sync + fmt::Debug {
    fn now(&self) -> SystemTime;
}

#[derive(Debug, Default, Clone, Copy)]
pub struct SystemClock;

impl Clock for SystemClock {
    fn now(&self) -> SystemTime {
        SystemTime::now()
    }
}

#[derive(Clone)]
pub struct PendingState {
    pub value: SecretString,
    pub expires: SystemTime,
}

impl fmt::Debug for PendingState {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PendingState")
            .field("value", &self.value)
            .field("expires", &self.expires)
            .finish()
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedCallback {
    pub refresh_token: SecretString,
    pub email: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct TokenReply {
    pub id_token: SecretString,
    pub refresh_token: SecretString,
    pub expires_in: String,
}

impl TokenReply {
    pub fn expires_in_duration(&self) -> Duration {
        let secs = self
            .expires_in
            .trim()
            .parse::<f64>()
            .ok()
            .filter(|v| v.is_finite() && *v > 0.0)
            .unwrap_or(0.0);
        Duration::try_from_secs_f64(secs).unwrap_or(Duration::ZERO)
    }
}

pub fn generate_state() -> Result<SecretString, AccountError> {
    let mut bytes = [0u8; 32];
    getrandom::fill(&mut bytes).map_err(|_| AccountError::RandomUnavailable)?;
    let mut hex = String::with_capacity(64);
    for byte in bytes {
        use std::fmt::Write as _;
        let _written = write!(&mut hex, "{byte:02x}");
    }
    Ok(SecretString::new(hex))
}

// Mirrors `Account.signIn` URL construction in `Sources/Friday/Account.swift` L57-65.
pub fn build_sign_in_url(gateway: &Url, state: &SecretString) -> Result<Url, AccountError> {
    let root = with_trailing_slash(gateway);
    let mut url =
        Url::parse(&format!("{root}signin")).map_err(|_| AccountError::InvalidGatewayAddress)?;
    url.query_pairs_mut().append_pair("state", state.expose());
    Ok(url)
}

// Mirrors `Account.handle(url:)` in `Sources/Friday/Account.swift` L136-145.
pub fn parse_callback_url(
    url: &Url,
    pending: &PendingState,
    now: SystemTime,
) -> Option<ParsedCallback> {
    if url.scheme() != "friday" || url.host_str() != Some("auth") {
        return None;
    }
    if pending.expires <= now {
        return None;
    }
    let state = single_query_value(url, "state")?;
    if !pending.value.constant_time_eq(&state) {
        return None;
    }
    let token = single_query_value(url, "refresh_token")?;
    if token.is_empty() {
        return None;
    }
    let email = single_query_value(url, "email").filter(|s| !s.is_empty());
    Some(ParsedCallback {
        refresh_token: SecretString::new(token),
        email,
    })
}

fn single_query_value(url: &Url, name: &str) -> Option<String> {
    let mut matches = url
        .query_pairs()
        .filter(|(key, _)| key == name)
        .map(|(_, value)| value.into_owned());
    let first = matches.next()?;
    if matches.next().is_some() {
        return None;
    }
    Some(first)
}

pub fn with_trailing_slash(base: &Url) -> String {
    let text = base.as_str();
    if text.ends_with('/') {
        text.to_owned()
    } else {
        format!("{text}/")
    }
}

#[derive(Debug, Clone)]
pub struct TokenExchanger {
    http: reqwest::Client,
    endpoint: Url,
}

impl TokenExchanger {
    pub fn new(endpoint: Url) -> Result<Self, AccountError> {
        let http = build_ordinary_http_client()?;
        Ok(Self { http, endpoint })
    }

    pub fn default_firebase() -> Result<Self, AccountError> {
        let endpoint = Url::parse(DEFAULT_TOKEN_ENDPOINT)
            .map_err(|_| AccountError::InvalidFirebaseEndpoint)?;
        Self::new(endpoint)
    }

    // Mirrors `Account.exchange(_:)` in `Sources/Friday/Account.swift` L247-266.
    pub async fn exchange(
        &self,
        api_key: &str,
        refresh_token: &SecretString,
    ) -> Result<TokenReply, AccountError> {
        if api_key.trim().is_empty() {
            return Err(AccountError::MissingFirebaseApiKey);
        }
        let mut url = self.endpoint.clone();
        url.query_pairs_mut().append_pair("key", api_key);

        let body = form_urlencoded::Serializer::new(String::new())
            .append_pair("grant_type", "refresh_token")
            .append_pair("refresh_token", refresh_token.expose())
            .finish();

        let response = self
            .http
            .post(url)
            .header(
                reqwest::header::CONTENT_TYPE,
                "application/x-www-form-urlencoded",
            )
            .body(body)
            .send()
            .await
            .map_err(|_| AccountError::RefreshFailed)?;

        if response.status().as_u16() != 200 {
            return Err(AccountError::RefreshFailed);
        }

        let bytes = response
            .bytes()
            .await
            .map_err(|_| AccountError::RefreshFailed)?;
        serde_json::from_slice::<TokenReply>(&bytes).map_err(|_| AccountError::RefreshFailed)
    }
}

pub fn build_ordinary_http_client() -> Result<reqwest::Client, AccountError> {
    #[expect(
        deprecated,
        reason = "ring avoids aws-lc-rs cmake/nasm/perl build requirements on Windows"
    )]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    let tls_config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(|err| AccountError::HttpClientConfig {
            detail: err.to_string(),
        })?
        .with_root_certificates(roots)
        .with_no_client_auth();

    reqwest::Client::builder()
        .connect_timeout(ORDINARY_CONNECT_TIMEOUT)
        .timeout(ORDINARY_REQUEST_TIMEOUT)
        .redirect(reqwest::redirect::Policy::none())
        .tls_backend_preconfigured(tls_config)
        .build()
        .map_err(|err| AccountError::HttpClientConfig {
            detail: err.to_string(),
        })
}
