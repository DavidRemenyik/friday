use std::path::PathBuf;
use std::time::Duration;

use friday_setup::config;
use serde_json::Value;

use super::error::ProviderError;
use super::http::{EventStream, SseLines, check_stream_http};
use super::omo_auth;
use super::types::ProviderSnapshot;
use super::url_policy::resolve_model;

pub use super::omo_chatgpt_translate::{CodexEvents, request_body};

pub fn stream(
    http: reqwest::Client,
    snapshot: ProviderSnapshot,
    user_home: PathBuf,
    model: String,
    body: Value,
    timeout: Duration,
) -> EventStream {
    stream_with_urls(
        http,
        snapshot,
        user_home,
        config::OMO_CHATGPT_URL.to_owned(),
        config::OMO_CHATGPT_TOKEN_URL.to_owned(),
        model,
        body,
        timeout,
    )
}

#[expect(
    clippy::too_many_arguments,
    reason = "internal test seam for overriding Codex and OAuth endpoints"
)]
pub fn stream_with_urls(
    http: reqwest::Client,
    snapshot: ProviderSnapshot,
    user_home: PathBuf,
    codex_url: String,
    token_url: String,
    model: String,
    body: Value,
    timeout: Duration,
) -> EventStream {
    EventStream::spawn(move |tx| async move {
        let auth = match omo_auth::chatgpt_credentials(&user_home, &token_url, &http).await {
            Ok(a) => a,
            Err(err) => {
                let _sent = tx.send(Err(err)).await;
                return;
            }
        };
        let resolved = resolve_model(&model, &snapshot);
        let payload = match serde_json::to_vec(&request_body(&resolved, &body)) {
            Ok(bytes) => bytes,
            Err(err) => {
                let _sent = tx
                    .send(Err(ProviderError::new(format!(
                        "Could not encode ChatGPT request: {err}"
                    ))))
                    .await;
                return;
            }
        };
        let response = match http
            .post(&codex_url)
            .timeout(timeout)
            .header(
                reqwest::header::AUTHORIZATION,
                format!("Bearer {}", auth.access.expose()),
            )
            .header("chatgpt-account-id", &auth.account_id)
            .header("OpenAI-Beta", "responses=experimental")
            .header("originator", "codex_cli_rs")
            .header(reqwest::header::CONTENT_TYPE, "application/json")
            .header(reqwest::header::ACCEPT, "text/event-stream")
            .body(payload)
            .send()
            .await
        {
            Ok(resp) => resp,
            Err(err) => {
                let _sent = tx
                    .send(Err(ProviderError::new(format!(
                        "ChatGPT stream failed: {err}"
                    ))))
                    .await;
                return;
            }
        };
        let response = match check_stream_http(response, snapshot.backend.title()).await {
            Ok(resp) => resp,
            Err(err) => {
                let _sent = tx.send(Err(err)).await;
                return;
            }
        };
        let mut lines = SseLines::new(response, snapshot.backend.title());
        let mut events = CodexEvents::new();
        loop {
            let line = match lines.next_line().await {
                Ok(Some(line)) => line,
                Ok(None) => break,
                Err(err) => {
                    let _sent = tx.send(Err(err)).await;
                    return;
                }
            };
            match events.parse(&line) {
                Ok(Some(chunk)) => {
                    if tx.send(Ok(chunk)).await.is_err() {
                        return;
                    }
                }
                Ok(None) => {}
                Err(err) => {
                    let _sent = tx.send(Err(err)).await;
                    return;
                }
            }
            if events.completed() {
                break;
            }
        }
        if !events.completed() {
            let _sent = tx
                .send(Err(ProviderError::new(
                    "ChatGPT stream ended before completion.",
                )))
                .await;
        }
    })
}

pub async fn generate(
    http: reqwest::Client,
    snapshot: ProviderSnapshot,
    user_home: PathBuf,
    model: String,
    body: Value,
    timeout: Duration,
) -> Result<Value, ProviderError> {
    let mut events = stream(http, snapshot, user_home, model, body, timeout);
    collect_generate_stream(&mut events).await
}

pub async fn collect_generate_stream(events: &mut EventStream) -> Result<Value, ProviderError> {
    let mut parts: Vec<Value> = Vec::new();
    let mut usage: Option<Value> = None;
    while let Some(item) = events.next().await {
        let chunk = item?;
        if let Some(chunk_parts) = chunk
            .get("candidates")
            .and_then(Value::as_array)
            .and_then(|c| c.first())
            .and_then(|c| c.get("content"))
            .and_then(|c| c.get("parts"))
            .and_then(Value::as_array)
        {
            for part in chunk_parts {
                if let Some(text) = part.get("text").and_then(Value::as_str)
                    && let Some(last) = parts.last_mut()
                    && let Some(prev) = last.get("text").and_then(Value::as_str)
                {
                    let combined = format!("{prev}{text}");
                    if let Some(obj) = last.as_object_mut() {
                        obj.insert("text".to_owned(), Value::String(combined));
                    }
                } else {
                    parts.push(part.clone());
                }
            }
        }
        if let Some(counts) = chunk.get("usageMetadata") {
            usage = Some(counts.clone());
        }
    }
    let mut reply = CodexEvents::reply(&parts);
    if let Some(counts) = usage
        && let Some(obj) = reply.as_object_mut()
    {
        obj.insert("usageMetadata".to_owned(), counts);
    }
    Ok(reply)
}
