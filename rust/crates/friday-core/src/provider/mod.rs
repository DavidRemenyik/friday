pub mod anthropic_translate;
pub mod backend_anthropic;
pub mod backend_cloud;
pub mod backend_gemini;
pub mod backend_omo_chatgpt;
pub mod backend_omo_claude;
pub mod backend_openai;
mod backend_openai_search;
mod backend_openai_stream;
pub mod dispatch;
pub mod error;
pub mod http;
mod lease;
pub mod omo_auth;
mod omo_chatgpt_events;
pub mod omo_chatgpt_translate;
mod omo_lock;
pub mod openai_content;
pub mod openai_reply;
pub mod openai_translate;
mod readiness;
pub mod selftest;
mod selftest_http;
mod selftest_mock;
mod selftest_omo;
mod selftest_subscriptions;
mod store;
pub mod types;
pub mod url_policy;

use std::collections::BTreeMap;
use std::fmt;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::Value;
use tokio::sync::watch;

use crate::account::{Account, LiveRequest, SecretString};
use crate::home::FridayHome;

pub use dispatch::{DispatchContext, generate_with_snapshot, stream_events_with_snapshot};
pub use error::ProviderError;
pub use http::EventStream;
pub use openai_content::OpenAIContent;
pub use selftest::provider_selftest;
pub use selftest_http::local_routing_selftest;
pub use selftest_subscriptions::{omo_subscriptions_selftest, parse_omo_subscription_backend};
pub use store::ProviderConfig;
pub use types::{
    Backend, DEFAULT_ANTHROPIC_BASE, DEFAULT_GEMINI_BASE, DEFAULT_GEMINI_LIVE_BASE,
    DEFAULT_OPENAI_BASE, DEFAULT_OPENROUTER_BASE, Endpoint, OPENAI_DRIVE_MODEL,
    OPENAI_SEARCH_MODEL, ProviderReadiness, ProviderSettings, ProviderSnapshot,
    REALTIME_DEFAULT_MODEL, RealtimeRequest, realtime_model_name,
};
pub use url_policy::{
    build_ordinary_http_client, is_fast_model, is_loopback, needs_gemini_only, normalize_schema,
    normalized_chat_url, reasoning_effort, resolve_model, validate_loopback_endpoint,
};

use lease::{
    apply_endpoint_update, build_live_request, build_realtime_request, run_test_connection,
};
use readiness::compute_readiness;
use store::{
    ProviderInner, build_snapshot, default_from_env, effective_gemini_key, effective_text_key,
    load_settings, save_settings,
};

pub struct Provider {
    file: PathBuf,
    env: BTreeMap<String, String>,
    user_home: PathBuf,
    cwd: PathBuf,
    omo_google_key: SecretString,
    account: Option<Arc<Account>>,
    http: reqwest::Client,
    inner: Mutex<ProviderInner>,
    readiness_tx: watch::Sender<ProviderReadiness>,
}

impl fmt::Debug for Provider {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Provider")
            .field("file", &self.file)
            .field("readiness", &self.readiness())
            .finish_non_exhaustive()
    }
}

impl Provider {
    pub fn from_home(
        home: &FridayHome,
        account: Option<Arc<Account>>,
    ) -> Result<Self, ProviderError> {
        let user_home = omo_auth::default_user_home();
        let omo_google_key = omo_auth::google_key(&user_home);
        Self::new(ProviderConfig {
            file: home.join("provider.json"),
            env: std::env::vars().collect(),
            user_home,
            cwd: home.path().to_path_buf(),
            omo_google_key,
            account,
        })
    }

    pub fn new(config: ProviderConfig) -> Result<Self, ProviderError> {
        let http = build_ordinary_http_client()?;
        let signed_in = config
            .account
            .as_ref()
            .is_some_and(|acc| acc.is_signed_in());
        let settings = load_settings(&config.file).unwrap_or_else(|| {
            default_from_env(&config.env, config.omo_google_key.as_ref(), signed_in)
        });
        let inner = ProviderInner::new(settings);
        let omo_google_key = config
            .omo_google_key
            .unwrap_or_else(|| SecretString::new(""));
        let initial = compute_readiness(
            &inner,
            &config.env,
            &config.user_home,
            &omo_google_key,
            config.account.as_deref(),
        );
        let (readiness_tx, _) = watch::channel(initial);
        Ok(Self {
            file: config.file,
            env: config.env,
            user_home: config.user_home,
            cwd: config.cwd,
            omo_google_key,
            account: config.account,
            http,
            inner: Mutex::new(inner),
            readiness_tx,
        })
    }

    pub fn settings(&self) -> ProviderSettings {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .settings
            .clone()
    }

    pub fn set_settings(&self, next: ProviderSettings) {
        let to_save = {
            let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            if guard.settings == next {
                return;
            }
            guard.settings = next;
            self.publish(&guard);
            guard.settings.clone()
        };
        save_settings(&self.file, &to_save);
    }

    pub fn refresh_readiness(&self) {
        let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        self.publish(&guard);
    }

    pub fn readiness(&self) -> ProviderReadiness {
        self.readiness_tx.borrow().clone()
    }

    pub fn subscribe_readiness(&self) -> watch::Receiver<ProviderReadiness> {
        self.readiness_tx.subscribe()
    }

    pub fn endpoint(&self) -> Option<Endpoint> {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .endpoint
            .clone()
    }

    pub fn clear_endpoint(&self, owner: &str) {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.endpoint.as_ref().is_some_and(|ep| ep.owner == owner) {
            guard.endpoint = None;
            self.publish(&guard);
        }
    }

    pub fn set_endpoint(&self, input: &Value, owner: &str) -> Value {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let (reply, changed) = apply_endpoint_update(&mut guard.endpoint, input, owner);
        if changed {
            self.publish(&guard);
        }
        reply
    }

    pub fn effective_gemini_key(&self) -> SecretString {
        let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        effective_gemini_key(&guard.settings, &self.env, &self.omo_google_key)
    }

    pub fn effective_text_key(&self) -> SecretString {
        let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        effective_text_key(&guard.settings, &self.env)
    }

    pub fn snapshot(&self) -> ProviderSnapshot {
        let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        build_snapshot(&guard, &self.env, &self.omo_google_key)
    }

    pub fn dispatch_context(&self) -> DispatchContext {
        DispatchContext {
            http: self.http.clone(),
            account: self.account.clone(),
            user_home: self.user_home.clone(),
            cwd: self.cwd.clone(),
        }
    }

    pub async fn live_request(&self) -> Result<LiveRequest, ProviderError> {
        let snap = self.snapshot();
        let key = self.effective_gemini_key();
        build_live_request(&snap, &key, self.account.as_deref()).await
    }

    pub fn realtime_request(&self, model: &str) -> Result<RealtimeRequest, ProviderError> {
        let snap = self.snapshot();
        let key = self.effective_text_key();
        build_realtime_request(&snap, &key, model)
    }

    pub async fn generate(
        &self,
        model: &str,
        body: &Value,
        timeout: Duration,
    ) -> Result<Value, ProviderError> {
        let snap = self.snapshot();
        generate_with_snapshot(&self.dispatch_context(), &snap, model, body, timeout).await
    }

    pub fn stream_events(
        &self,
        model: &str,
        body: &Value,
        timeout: Duration,
        pinned: Option<ProviderSnapshot>,
    ) -> EventStream {
        let snap = pinned.unwrap_or_else(|| self.snapshot());
        stream_events_with_snapshot(&self.dispatch_context(), &snap, model, body, timeout)
    }

    pub async fn test_connection(&self) -> Result<String, ProviderError> {
        let snap = self.snapshot();
        run_test_connection(&self.dispatch_context(), &snap).await
    }

    fn publish(&self, guard: &ProviderInner) {
        let next = compute_readiness(
            guard,
            &self.env,
            &self.user_home,
            &self.omo_google_key,
            self.account.as_deref(),
        );
        let _prev = self.readiness_tx.send_replace(next);
    }
}
