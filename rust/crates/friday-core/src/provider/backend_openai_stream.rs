use std::collections::BTreeMap;
use std::time::Duration;

use serde_json::{Value, json};

use super::backend_openai::{build_openai_request, to_reqwest};
use super::error::ProviderError;
use super::http::{EventStream, SseLines, check_stream_http};
use super::openai_content::OpenAIContent;
use super::types::ProviderSnapshot;

type ToolBuffers = BTreeMap<i64, (String, String, String)>;

pub fn stream(
    http: reqwest::Client,
    snapshot: ProviderSnapshot,
    model: String,
    body: Value,
    timeout: Duration,
) -> EventStream {
    EventStream::spawn(move |tx| async move {
        let title = snapshot.backend.title();
        let req = match build_openai_request(&snapshot, &model, &body, true)
            .and_then(|built| to_reqwest(&http, &built, timeout))
        {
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
                        "{title} stream failed: {err}"
                    ))))
                    .await;
                return;
            }
        };
        let response = match check_stream_http(response, title).await {
            Ok(resp) => resp,
            Err(err) => {
                let _sent = tx.send(Err(err)).await;
                return;
            }
        };
        let mut lines = SseLines::new(response, title);
        let mut filter = OpenAIContent::new();
        let mut tool_buffers = ToolBuffers::new();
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
            let payload = rest.trim();
            if payload == "[DONE]" {
                break;
            }
            let Ok(chunk) = serde_json::from_str::<Value>(payload) else {
                continue;
            };
            match process_chunk(&chunk, title, &mut filter, &mut tool_buffers) {
                Ok(Some(out)) => {
                    if tx.send(Ok(out)).await.is_err() {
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
        for final_chunk in flush_stream(&mut filter, tool_buffers) {
            if tx.send(Ok(final_chunk)).await.is_err() {
                return;
            }
        }
    })
}

fn process_chunk(
    chunk: &Value,
    title: &str,
    filter: &mut OpenAIContent,
    tool_buffers: &mut ToolBuffers,
) -> Result<Option<Value>, ProviderError> {
    if let Some(err) = chunk.get("error").and_then(Value::as_object) {
        let msg = err
            .get("message")
            .and_then(Value::as_str)
            .map_or_else(|| format!("{title} stream failed"), str::to_owned);
        return Err(ProviderError::new(msg));
    }
    let Some(delta) = chunk
        .get("choices")
        .and_then(Value::as_array)
        .and_then(|c| c.first())
        .and_then(|c| c.get("delta"))
        .and_then(Value::as_object)
    else {
        return Ok(None);
    };
    let mut parts: Vec<Value> = Vec::new();
    if let Some(reasoning) = delta
        .get("reasoning_content")
        .and_then(Value::as_str)
        .or_else(|| delta.get("reasoning").and_then(Value::as_str))
        && !reasoning.is_empty()
    {
        parts.push(json!({ "text": reasoning, "thought": true }));
    }
    if let Some(text) = delta.get("content").and_then(Value::as_str)
        && !text.is_empty()
    {
        let visible = filter.push(text);
        if !visible.is_empty() {
            parts.push(json!({ "text": visible }));
        }
    }
    if let Some(tcs) = delta.get("tool_calls").and_then(Value::as_array) {
        for tc in tcs {
            let idx = tc.get("index").and_then(Value::as_i64).unwrap_or(0);
            let entry = tool_buffers.entry(idx).or_default();
            if let Some(id) = tc.get("id").and_then(Value::as_str)
                && !id.is_empty()
            {
                id.clone_into(&mut entry.0);
            }
            if let Some(fn_obj) = tc.get("function").and_then(Value::as_object) {
                if let Some(name) = fn_obj.get("name").and_then(Value::as_str)
                    && !name.is_empty()
                {
                    entry.1.push_str(name);
                }
                if let Some(args) = fn_obj.get("arguments").and_then(Value::as_str) {
                    entry.2.push_str(args);
                }
            }
        }
    }
    if parts.is_empty() {
        Ok(None)
    } else {
        Ok(Some(
            json!({ "candidates": [{ "content": { "role": "model", "parts": parts } }] }),
        ))
    }
}

fn flush_stream(filter: &mut OpenAIContent, tool_buffers: ToolBuffers) -> Vec<Value> {
    let mut chunks = Vec::new();
    let tail = filter.finish();
    let mut fallback: Vec<Value> = if tail.is_empty() {
        Vec::new()
    } else {
        vec![json!({ "text": tail })]
    };
    if tool_buffers.is_empty() {
        fallback.extend(OpenAIContent::calls(filter.markup()));
    }
    if !fallback.is_empty() {
        chunks
            .push(json!({ "candidates": [{ "content": { "role": "model", "parts": fallback } }] }));
    }
    if !tool_buffers.is_empty() {
        let parts: Vec<Value> = tool_buffers
            .into_iter()
            .filter_map(|(idx, (id, name, raw_args))| {
                if name.is_empty() {
                    return None;
                }
                let call_id = if id.is_empty() {
                    format!("call_{idx}_{name}")
                } else {
                    id
                };
                let args = serde_json::from_str::<Value>(&raw_args)
                    .ok()
                    .filter(Value::is_object)
                    .unwrap_or_else(|| json!({}));
                Some(json!({ "functionCall": { "id": call_id, "name": name, "args": args } }))
            })
            .collect();
        if !parts.is_empty() {
            chunks.push(
                json!({ "candidates": [{ "content": { "role": "model", "parts": parts } }] }),
            );
        }
    }
    chunks
}
