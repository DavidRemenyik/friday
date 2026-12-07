use std::collections::BTreeMap;
use std::time::Duration;

use serde_json::{Value, json};
use url::Url;

use super::error::ProviderError;
use super::http::{EventStream, SseLines, check_http, check_stream_http};
use super::types::ProviderSnapshot;
use super::url_policy::resolve_model;

pub use super::anthropic_translate::{anthropic_request_body, anthropic_response_to_gemini};

fn build_request(
    http: &reqwest::Client,
    snapshot: &ProviderSnapshot,
    model: &str,
    body: &Value,
    stream: bool,
    timeout: Duration,
) -> Result<reqwest::RequestBuilder, ProviderError> {
    if snapshot.text_key.is_empty() {
        return Err(ProviderError::new(
            "Add your Anthropic API key in Account settings.",
        ));
    }
    let resolved = resolve_model(model, snapshot);
    let base = snapshot.anthropic_base.trim_end_matches('/');
    let url = Url::parse(&format!("{base}/messages"))
        .map_err(|_| ProviderError::new("Invalid Anthropic endpoint"))?;
    let payload = serde_json::to_vec(&anthropic_request_body(&resolved, body, stream))
        .map_err(|err| ProviderError::new(format!("Could not encode Anthropic request: {err}")))?;
    Ok(http
        .post(url)
        .timeout(timeout)
        .header("x-api-key", snapshot.text_key.expose())
        .header("anthropic-version", "2023-06-01")
        .header(reqwest::header::CONTENT_TYPE, "application/json")
        .body(payload))
}

pub async fn generate(
    http: &reqwest::Client,
    snapshot: &ProviderSnapshot,
    model: &str,
    body: &Value,
    timeout: Duration,
) -> Result<Value, ProviderError> {
    let response = build_request(http, snapshot, model, body, false, timeout)?
        .send()
        .await
        .map_err(|err| ProviderError::new(format!("Anthropic request failed: {err}")))?;
    let status = response.status().as_u16();
    let data = response
        .bytes()
        .await
        .map(|b| b.to_vec())
        .map_err(|err| ProviderError::new(format!("Anthropic response read failed: {err}")))?;
    check_http(status, &data, "Anthropic")?;
    let reply: Value = serde_json::from_slice(&data)
        .map_err(|_| ProviderError::new("Anthropic returned an unreadable reply"))?;
    anthropic_response_to_gemini(&reply)
}

pub fn stream(
    http: reqwest::Client,
    snapshot: ProviderSnapshot,
    model: String,
    body: Value,
    timeout: Duration,
) -> EventStream {
    EventStream::spawn(move |tx| async move {
        let req = match build_request(&http, &snapshot, &model, &body, true, timeout) {
            Ok(r) => r,
            Err(err) => {
                let _sent = tx.send(Err(err)).await;
                return;
            }
        };
        let response = match req.send().await {
            Ok(resp) => resp,
            Err(err) => {
                let _sent = tx
                    .send(Err(ProviderError::new(format!(
                        "Anthropic stream failed: {err}"
                    ))))
                    .await;
                return;
            }
        };
        let response = match check_stream_http(response, "Anthropic").await {
            Ok(resp) => resp,
            Err(err) => {
                let _sent = tx.send(Err(err)).await;
                return;
            }
        };
        let mut lines = SseLines::new(response, "Anthropic");
        let mut tool_buffers: BTreeMap<i64, (String, String, String)> = BTreeMap::new();
        loop {
            let line = match lines.next_line().await {
                Ok(Some(line)) => line,
                Ok(None) => break,
                Err(err) => {
                    let _sent = tx.send(Err(err)).await;
                    return;
                }
            };
            let Some(rest) = line.strip_prefix("data:") else {
                continue;
            };
            let Ok(event) = serde_json::from_str::<Value>(rest.trim()) else {
                continue;
            };
            match process_sse_event(&event, &mut tool_buffers) {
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
        }
    })
}

fn process_sse_event(
    event: &Value,
    tool_buffers: &mut BTreeMap<i64, (String, String, String)>,
) -> Result<Option<Value>, ProviderError> {
    match event.get("type").and_then(Value::as_str) {
        Some("error") => {
            let msg = event
                .get("error")
                .and_then(|e| e.get("message"))
                .and_then(Value::as_str)
                .unwrap_or("Anthropic stream failed");
            Err(ProviderError::new(msg))
        }
        Some("content_block_start") => {
            if let Some(idx) = event.get("index").and_then(Value::as_i64)
                && let Some(block) = event.get("content_block")
                && block.get("type").and_then(Value::as_str) == Some("tool_use")
            {
                let name = block
                    .get("name")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                let id = block
                    .get("id")
                    .and_then(Value::as_str)
                    .map_or_else(|| format!("toolu_{idx}_{name}"), str::to_owned);
                tool_buffers.insert(idx, (id, name, String::new()));
            }
            Ok(None)
        }
        Some("content_block_delta") => {
            let Some(delta) = event.get("delta") else {
                return Ok(None);
            };
            match delta.get("type").and_then(Value::as_str) {
                Some("text_delta") => Ok(delta
                    .get("text")
                    .and_then(Value::as_str)
                    .filter(|t| !t.is_empty())
                    .map(|t| {
                        json!({ "candidates": [{ "content": { "role": "model", "parts": [{ "text": t }] } }] })
                    })),
                Some("thinking_delta") => Ok(delta
                    .get("thinking")
                    .and_then(Value::as_str)
                    .filter(|t| !t.is_empty())
                    .map(|t| {
                        json!({ "candidates": [{ "content": { "role": "model", "parts": [{ "text": t, "thought": true }] } }] })
                    })),
                Some("input_json_delta") => {
                    if let Some(idx) = event.get("index").and_then(Value::as_i64)
                        && let Some(piece) = delta.get("partial_json").and_then(Value::as_str)
                        && let Some(entry) = tool_buffers.get_mut(&idx)
                    {
                        entry.2.push_str(piece);
                    }
                    Ok(None)
                }
                _ => Ok(None),
            }
        }
        Some("content_block_stop") => {
            if let Some(idx) = event.get("index").and_then(Value::as_i64)
                && let Some((id, name, raw)) = tool_buffers.remove(&idx)
                && !name.is_empty()
            {
                let args = serde_json::from_str::<Value>(&raw)
                    .ok()
                    .filter(Value::is_object)
                    .unwrap_or_else(|| json!({}));
                return Ok(Some(json!({
                    "candidates": [{ "content": { "role": "model", "parts": [{ "functionCall": { "id": id, "name": name, "args": args } }] } }]
                })));
            }
            Ok(None)
        }
        _ => Ok(None),
    }
}
