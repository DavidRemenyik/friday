use std::time::Duration;

use friday_setup::tools;
use serde_json::{Value, json};
use url::Url;

use crate::account::SecretString;

use super::error::ProviderError;
use super::http::check_http;
use super::openai_translate::{openai_request_body, openai_response_to_gemini};
use super::types::{Backend, ProviderSnapshot};
use super::url_policy::{is_loopback, normalize_schema, normalized_chat_url, resolve_model};

pub use super::backend_openai_search::web_search;
pub use super::backend_openai_stream::stream;

#[derive(Debug, Clone)]
pub struct BuiltOpenAIRequest {
    pub url: Url,
    pub payload: Value,
    pub authorization: Option<SecretString>,
    pub openrouter_headers: bool,
}

pub fn build_openai_request(
    snapshot: &ProviderSnapshot,
    model: &str,
    body: &Value,
    stream_flag: bool,
) -> Result<BuiltOpenAIRequest, ProviderError> {
    let mut resolved = resolve_model(model, snapshot);
    let mut payload = openai_request_body(&resolved, body, stream_flag);
    let vision_url = pick_vision_route(snapshot, &mut resolved, &mut payload);
    if resolved.is_empty() {
        return Err(ProviderError::new("Set a model name in Account settings."));
    }
    let url = resolve_openai_url(snapshot, vision_url)?;
    if !is_loopback(&url) && snapshot.text_key.is_empty() {
        return Err(ProviderError::new(format!(
            "Add your {} API key in Account settings.",
            snapshot.backend.title()
        )));
    }
    if snapshot.endpoint.is_some()
        && let Some(obj) = payload.as_object_mut()
    {
        obj.insert(
            "chat_template_kwargs".to_owned(),
            json!({ "enable_thinking": false }),
        );
    }
    maybe_append_web_search(snapshot.backend, body, &mut payload);
    let authorization = if snapshot.text_key.is_empty() {
        None
    } else {
        Some(SecretString::new(format!(
            "Bearer {}",
            snapshot.text_key.expose()
        )))
    };
    Ok(BuiltOpenAIRequest {
        url,
        payload,
        authorization,
        openrouter_headers: snapshot.backend == Backend::OpenRouter,
    })
}

fn pick_vision_route(
    snapshot: &ProviderSnapshot,
    resolved: &mut String,
    payload: &mut Value,
) -> Option<Url> {
    let ep = snapshot.endpoint.as_ref()?;
    let vision_url = ep.vision_url.as_ref()?;
    let has_images = payload
        .get("messages")
        .and_then(Value::as_array)
        .is_some_and(|msgs| {
            msgs.iter().any(|msg| {
                msg.get("content")
                    .and_then(Value::as_array)
                    .is_some_and(|items| {
                        items.iter().any(|item| {
                            item.get("type").and_then(Value::as_str) == Some("image_url")
                        })
                    })
            })
        });
    if !has_images {
        return None;
    }
    if let Some(vision_model) = ep.vision_model.as_ref() {
        vision_model.clone_into(resolved);
        if let Some(obj) = payload.as_object_mut() {
            obj.insert("model".to_owned(), Value::String(resolved.clone()));
        }
    }
    Some(vision_url.clone())
}

fn resolve_openai_url(
    snapshot: &ProviderSnapshot,
    vision_url: Option<Url>,
) -> Result<Url, ProviderError> {
    match snapshot.backend {
        Backend::OpenAI => normalized_chat_url(&snapshot.openai_base)
            .ok_or_else(|| ProviderError::new("Invalid OpenAI URL")),
        Backend::OpenRouter => normalized_chat_url(&snapshot.openrouter_base)
            .ok_or_else(|| ProviderError::new("Invalid OpenRouter URL")),
        Backend::Custom => vision_url
            .or_else(|| normalized_chat_url(&snapshot.base_url))
            .ok_or_else(|| ProviderError::new("Set a valid base URL in Account settings.")),
        Backend::Cloud
        | Backend::Gemini
        | Backend::OmoChatGPT
        | Backend::Anthropic
        | Backend::OmoClaude => Err(ProviderError::new("Unsupported OpenAI backend")),
    }
}

fn maybe_append_web_search(backend: Backend, body: &Value, payload: &mut Value) {
    let wants_search = backend == Backend::OpenAI
        && body
            .get("tools")
            .and_then(Value::as_array)
            .is_some_and(|t| {
                t.iter()
                    .any(|item| item.get("googleSearch").is_some_and(|v| !v.is_null()))
            });
    if !wants_search {
        return;
    }
    let decl = tools::web_search();
    let search_fn = json!({
        "type": "function",
        "function": {
            "name": "web_search",
            "description": decl.get("description").cloned().unwrap_or_else(|| json!("")),
            "parameters": decl.get("parameters").map_or_else(|| json!({}), normalize_schema),
        }
    });
    if let Some(obj) = payload.as_object_mut() {
        let mut list = obj
            .remove("tools")
            .and_then(|v| match v {
                Value::Array(arr) => Some(arr),
                _ => None,
            })
            .unwrap_or_default();
        list.push(search_fn);
        obj.insert("tools".to_owned(), Value::Array(list));
    }
}

pub(crate) fn to_reqwest(
    http: &reqwest::Client,
    built: &BuiltOpenAIRequest,
    timeout: Duration,
) -> Result<reqwest::RequestBuilder, ProviderError> {
    let bytes = serde_json::to_vec(&built.payload)
        .map_err(|err| ProviderError::new(format!("Could not encode OpenAI request: {err}")))?;
    let mut req = http
        .post(built.url.clone())
        .timeout(timeout)
        .header(reqwest::header::CONTENT_TYPE, "application/json")
        .body(bytes);
    if let Some(auth) = &built.authorization {
        req = req.header(reqwest::header::AUTHORIZATION, auth.expose());
    }
    if built.openrouter_headers {
        req = req
            .header("HTTP-Referer", "https://friday.vastveit.dev")
            .header("X-Title", "Friday");
    }
    Ok(req)
}

pub async fn generate(
    http: &reqwest::Client,
    snapshot: &ProviderSnapshot,
    model: &str,
    body: &Value,
    timeout: Duration,
) -> Result<Value, ProviderError> {
    let built = build_openai_request(snapshot, model, body, false)?;
    let response = to_reqwest(http, &built, timeout)?
        .send()
        .await
        .map_err(|err| {
            ProviderError::new(format!(
                "{} request failed: {err}",
                snapshot.backend.title()
            ))
        })?;
    let status = response.status().as_u16();
    let data = response.bytes().await.map(|b| b.to_vec()).map_err(|err| {
        ProviderError::new(format!(
            "{} response read failed: {err}",
            snapshot.backend.title()
        ))
    })?;
    check_http(status, &data, snapshot.backend.title())?;
    let reply: Value = serde_json::from_slice(&data).map_err(|_| {
        ProviderError::new(format!(
            "{} returned an unreadable reply",
            snapshot.backend.title()
        ))
    })?;
    openai_response_to_gemini(&reply)
}
