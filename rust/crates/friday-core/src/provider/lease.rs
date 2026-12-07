use std::time::Duration;

use friday_setup::config::MEMORY_MODEL;
use serde_json::{Value, json};
use url::Url;

use crate::account::{Account, CloudRequest, LiveRequest, SecretString};

use super::dispatch::{DispatchContext, generate_with_snapshot};
use super::error::ProviderError;
use super::types::{Backend, Endpoint, ProviderSnapshot, RealtimeRequest};
use super::url_policy::{resolve_model, validate_loopback_endpoint};

pub(crate) fn apply_endpoint_update(
    current: &mut Option<Endpoint>,
    input: &Value,
    owner: &str,
) -> (Value, bool) {
    if current.as_ref().is_some_and(|ep| ep.owner != owner) {
        return (
            json!({ "error": "Another extension owns the model endpoint." }),
            false,
        );
    }
    let Some(map) = input.as_object() else {
        return (
            json!({ "error": "Supply a model and HTTP loopback endpoint (and optionally a vision endpoint)." }),
            false,
        );
    };
    if map.keys().all(|k| k == "op" || k == "lease") {
        let changed = current.as_ref().is_some_and(|ep| ep.owner == owner);
        if changed {
            *current = None;
        }
        return (json!({}), changed);
    }
    let vision = map
        .get("visionURL")
        .and_then(Value::as_str)
        .and_then(validate_loopback_endpoint);
    let vision_model = map
        .get("visionModel")
        .and_then(Value::as_str)
        .map(str::to_owned);
    let url = map
        .get("url")
        .and_then(Value::as_str)
        .and_then(validate_loopback_endpoint);
    let model = map
        .get("model")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let vision_url_ok = !map.contains_key("visionURL") || vision.is_some();
    let vision_model_ok = !map.contains_key("visionModel")
        || (vision.is_some() && vision_model.as_deref().is_some_and(|m| !m.is_empty()));
    let (Some(url), Some(model)) = (url, model) else {
        return (
            json!({ "error": "Supply a model and HTTP loopback endpoint (and optionally a vision endpoint)." }),
            false,
        );
    };
    if !vision_url_ok || !vision_model_ok {
        return (
            json!({ "error": "Supply a model and HTTP loopback endpoint (and optionally a vision endpoint)." }),
            false,
        );
    }
    *current = Some(Endpoint {
        owner: owner.to_owned(),
        url,
        model,
        vision_url: vision,
        vision_model,
    });
    (json!({}), true)
}

pub(crate) async fn build_live_request(
    snap: &ProviderSnapshot,
    effective_gemini_key: &SecretString,
    account: Option<&Account>,
) -> Result<LiveRequest, ProviderError> {
    if snap.endpoint.is_none() && snap.backend == Backend::Cloud {
        let acc = account.ok_or_else(|| ProviderError::new("Sign in to Friday first"))?;
        return Ok(acc.live_request().await?);
    }
    if effective_gemini_key.is_empty() {
        return Err(ProviderError::new(
            "Voice needs Friday Cloud or a Gemini API key in Account settings.",
        ));
    }
    let mut url = Url::parse(&snap.gemini_live_base)
        .map_err(|_| ProviderError::new("Invalid Gemini Live endpoint"))?;
    url.query_pairs_mut()
        .append_pair("key", effective_gemini_key.expose());
    Ok(LiveRequest {
        url,
        authorization: SecretString::new(""),
    })
}

pub(crate) fn build_realtime_request(
    snap: &ProviderSnapshot,
    effective_text_key: &SecretString,
    model: &str,
) -> Result<RealtimeRequest, ProviderError> {
    if effective_text_key.is_empty() {
        return Err(ProviderError::new(
            "Voice needs your OpenAI API key in Account settings.",
        ));
    }
    let ws_base = snap.openai_base.replacen("https://", "wss://", 1);
    let mut url = Url::parse(&format!("{ws_base}/realtime"))
        .map_err(|_| ProviderError::new("Invalid OpenAI Realtime endpoint"))?;
    url.query_pairs_mut().append_pair("model", model);
    Ok(RealtimeRequest {
        url,
        authorization: SecretString::new(format!("Bearer {}", effective_text_key.expose())),
    })
}

pub(crate) async fn run_test_connection(
    ctx: &DispatchContext,
    snap: &ProviderSnapshot,
) -> Result<String, ProviderError> {
    if snap.backend == Backend::Cloud {
        let account = ctx
            .account
            .as_deref()
            .ok_or_else(|| ProviderError::new("Sign in to Friday first"))?;
        let _token = account.id_token().await?;
        let req = CloudRequest::post("access", None, Duration::from_secs(20));
        let data = account.request(&req).await?;
        let access = serde_json::from_slice::<Value>(&data)
            .ok()
            .and_then(|v| v.get("access")?.as_str().map(str::to_owned))
            .unwrap_or_else(|| "unknown".to_owned());
        return Ok(if access == "approved" {
            "Connected to Friday Cloud".to_owned()
        } else {
            "Signed in (waitlisted)".to_owned()
        });
    }
    let body = json!({
        "contents": [{ "role": "user", "parts": [{ "text": "Reply with OK" }] }],
        "generationConfig": { "maxOutputTokens": 16 },
    });
    let reply =
        generate_with_snapshot(ctx, snap, MEMORY_MODEL, &body, Duration::from_secs(30)).await?;
    let text = crate::model::text(crate::model::content(&reply));
    if text.trim().is_empty() {
        return Err(ProviderError::new(
            "Connected, but received an empty reply.",
        ));
    }
    Ok(format!("Connected ({})", resolve_model(MEMORY_MODEL, snap)))
}
