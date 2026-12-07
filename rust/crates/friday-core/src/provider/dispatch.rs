use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use serde_json::Value;

use crate::account::Account;

use super::backend_anthropic;
use super::backend_cloud;
use super::backend_gemini;
use super::backend_omo_chatgpt;
use super::backend_omo_claude;
use super::backend_openai;
use super::error::ProviderError;
use super::http::EventStream;
use super::types::{Backend, ProviderSnapshot};
use super::url_policy::{needs_gemini_only, resolve_model};

#[derive(Clone)]
pub struct DispatchContext {
    pub http: reqwest::Client,
    pub account: Option<Arc<Account>>,
    pub user_home: PathBuf,
    pub cwd: PathBuf,
}

impl std::fmt::Debug for DispatchContext {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("DispatchContext")
            .field("has_account", &self.account.is_some())
            .field("user_home", &self.user_home)
            .field("cwd", &self.cwd)
            .finish_non_exhaustive()
    }
}

pub async fn generate_with_snapshot(
    ctx: &DispatchContext,
    snapshot: &ProviderSnapshot,
    model: &str,
    body: &Value,
    timeout: Duration,
) -> Result<Value, ProviderError> {
    if snapshot.endpoint.is_some() && needs_gemini_only(model, body) {
        return Err(ProviderError::new(
            "This feature is not available in local mode.",
        ));
    }
    if needs_gemini_only(model, body)
        && snapshot.backend != Backend::Cloud
        && snapshot.backend != Backend::Gemini
    {
        if snapshot.gemini_key.is_empty() {
            return Err(ProviderError::new(
                "This feature requires Friday Cloud or a Gemini API key in Account settings.",
            ));
        }
        return backend_gemini::generate(&ctx.http, snapshot, model, body, timeout).await;
    }
    match snapshot.backend {
        Backend::Cloud => {
            let account = ctx
                .account
                .as_deref()
                .ok_or_else(|| ProviderError::new("Sign in to Friday first"))?;
            backend_cloud::generate(account, model, body, timeout).await
        }
        Backend::Gemini => {
            backend_gemini::generate(&ctx.http, snapshot, model, body, timeout).await
        }
        Backend::OpenAI | Backend::OpenRouter | Backend::Custom => {
            backend_openai::generate(&ctx.http, snapshot, model, body, timeout).await
        }
        Backend::Anthropic => {
            backend_anthropic::generate(&ctx.http, snapshot, model, body, timeout).await
        }
        Backend::OmoClaude => {
            let resolved = resolve_model(model, snapshot);
            backend_omo_claude::generate(&ctx.user_home, &ctx.cwd, &resolved, body, timeout).await
        }
        Backend::OmoChatGPT => {
            backend_omo_chatgpt::generate(
                ctx.http.clone(),
                snapshot.clone(),
                ctx.user_home.clone(),
                model.to_owned(),
                body.clone(),
                timeout,
            )
            .await
        }
    }
}

pub fn stream_events_with_snapshot(
    ctx: &DispatchContext,
    snapshot: &ProviderSnapshot,
    model: &str,
    body: &Value,
    timeout: Duration,
) -> EventStream {
    if snapshot.endpoint.is_some() && needs_gemini_only(model, body) {
        return EventStream::failing(ProviderError::new(
            "This feature is not available in local mode.",
        ));
    }
    if needs_gemini_only(model, body)
        && snapshot.backend != Backend::Cloud
        && snapshot.backend != Backend::Gemini
    {
        if snapshot.gemini_key.is_empty() {
            return EventStream::failing(ProviderError::new(
                "This feature requires Friday Cloud or a Gemini API key in Account settings.",
            ));
        }
        return backend_gemini::stream(
            ctx.http.clone(),
            snapshot.clone(),
            model.to_owned(),
            body.clone(),
            timeout,
        );
    }
    match snapshot.backend {
        Backend::Cloud => {
            let Some(account) = ctx.account.as_ref().map(Arc::clone) else {
                return EventStream::failing(ProviderError::new("Sign in to Friday first"));
            };
            backend_cloud::stream(account, model.to_owned(), body.clone(), timeout)
        }
        Backend::Gemini => backend_gemini::stream(
            ctx.http.clone(),
            snapshot.clone(),
            model.to_owned(),
            body.clone(),
            timeout,
        ),
        Backend::OpenAI | Backend::OpenRouter | Backend::Custom => backend_openai::stream(
            ctx.http.clone(),
            snapshot.clone(),
            model.to_owned(),
            body.clone(),
            timeout,
        ),
        Backend::Anthropic => backend_anthropic::stream(
            ctx.http.clone(),
            snapshot.clone(),
            model.to_owned(),
            body.clone(),
            timeout,
        ),
        Backend::OmoChatGPT => backend_omo_chatgpt::stream(
            ctx.http.clone(),
            snapshot.clone(),
            ctx.user_home.clone(),
            model.to_owned(),
            body.clone(),
            timeout,
        ),
        Backend::OmoClaude => {
            let resolved = resolve_model(model, snapshot);
            backend_omo_claude::stream(
                ctx.user_home.clone(),
                ctx.cwd.clone(),
                resolved,
                body.clone(),
                timeout,
            )
        }
    }
}
