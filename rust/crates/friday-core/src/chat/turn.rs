use std::time::{Duration, Instant};

use serde_json::{Map, Value, json};
use tokio::sync::watch;

use crate::log::Log;
use crate::model::{Vertex, check};

use super::request::{build_request_body, message_to_content};
use super::tools::ChatToolRegistry;
use super::types::{ChatMessage, ChatMode};

pub use super::request::FORMATS_PROMPT;

const MAX_TOOL_ROUNDS: usize = 8;
const STREAM_TIMEOUT: Duration = Duration::from_secs(120);

#[derive(Debug)]
pub enum TurnUpdate {
    TextDelta(String),
    ThoughtDelta(String),
    Action(String),
}

#[derive(Debug)]
pub struct TurnInput {
    pub instruction: String,
    pub history: Vec<ChatMessage>,
    pub attachments: Vec<Value>,
    pub mode: ChatMode,
}

#[derive(Debug)]
pub enum TurnOutcome {
    Completed,
    Cancelled,
    Failed(String),
}

enum RoundResult {
    Parts(Vec<Value>),
    Cancelled,
    Failed(String),
}

async fn stream_round<F>(
    vertex: &Vertex,
    model: &str,
    body: &Value,
    cancel: &mut watch::Receiver<bool>,
    wrote_any_text: &mut bool,
    on_update: &mut F,
) -> RoundResult
where
    F: FnMut(TurnUpdate),
{
    let started = Instant::now();
    let mut first_ms: Option<u128> = None;
    let mut stream = vertex.stream_events(model, body, STREAM_TIMEOUT, None);
    let mut parts: Vec<Value> = Vec::new();
    loop {
        let next_chunk = tokio::select! {
            biased;
            changed = cancel.changed() => {
                if changed.is_err() || *cancel.borrow() {
                    stream.cancel();
                    return RoundResult::Cancelled;
                }
                continue;
            }
            item = stream.next() => item,
        };
        let Some(item) = next_chunk else {
            break;
        };
        let chunk = match item {
            Ok(c) => c,
            Err(err) => return RoundResult::Failed(err.to_string()),
        };
        if first_ms.is_none() {
            first_ms = Some(started.elapsed().as_millis());
        }
        if let Err(err) = check(&chunk, model) {
            return RoundResult::Failed(err.to_string());
        }
        let new_parts = chunk
            .pointer("/candidates/0/content/parts")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        for part in new_parts {
            let is_thought = part.get("thought").and_then(Value::as_bool) == Some(true);
            if let Some(piece) = part.get("text").and_then(Value::as_str)
                && !piece.is_empty()
            {
                if is_thought {
                    on_update(TurnUpdate::ThoughtDelta(piece.to_owned()));
                } else {
                    *wrote_any_text = true;
                    on_update(TurnUpdate::Action(String::new()));
                    on_update(TurnUpdate::TextDelta(piece.to_owned()));
                }
            }
            parts.push(part);
        }
    }
    Log::write(&format!(
        "chat timing: {model} first event {}, done {} ms",
        first_ms.map_or_else(|| "none".to_owned(), |ms| format!("{ms} ms")),
        started.elapsed().as_millis()
    ));
    if parts.is_empty() {
        RoundResult::Failed("Friday returned no answer".to_owned())
    } else {
        RoundResult::Parts(parts)
    }
}

async fn execute_tool_calls<F>(
    tools: &dyn ChatToolRegistry,
    calls: Vec<Value>,
    cancel: &mut watch::Receiver<bool>,
    on_update: &mut F,
) -> Option<Vec<Value>>
where
    F: FnMut(TurnUpdate),
{
    let mut responses: Vec<Value> = Vec::with_capacity(calls.len());
    let mut images: Vec<Value> = Vec::new();
    for call in calls {
        if *cancel.borrow() {
            return None;
        }
        let name = call
            .get("name")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned();
        let args = call
            .get("args")
            .filter(|v| v.is_object())
            .cloned()
            .unwrap_or_else(|| json!({}));
        on_update(TurnUpdate::Action(tools.describe(&name, &args)));
        let mut result = {
            let tool_fut = tools.run(&name, args);
            tokio::pin!(tool_fut);
            loop {
                tokio::select! {
                    biased;
                    changed = cancel.changed() => {
                        if changed.is_err() || *cancel.borrow() {
                            return None;
                        }
                    }
                    res = &mut tool_fut => break res,
                }
            }
        };
        if let Some(obj) = result.as_object_mut()
            && let Some(image_b64) = obj
                .remove("image")
                .and_then(|v| v.as_str().map(str::to_owned))
        {
            images.push(json!({
                "inlineData": { "mimeType": "image/jpeg", "data": image_b64 }
            }));
        }
        let mut resp_obj = Map::new();
        resp_obj.insert("name".to_owned(), Value::String(name));
        resp_obj.insert("response".to_owned(), result);
        if let Some(id) = call.get("id") {
            resp_obj.insert("id".to_owned(), id.clone());
        }
        responses.push(json!({ "functionResponse": Value::Object(resp_obj) }));
    }
    responses.extend(images);
    Some(responses)
}

pub async fn run_turn<F>(
    vertex: &Vertex,
    tools: &dyn ChatToolRegistry,
    input: TurnInput,
    mut cancel: watch::Receiver<bool>,
    mut on_update: F,
) -> TurnOutcome
where
    F: FnMut(TurnUpdate),
{
    let mut contents: Vec<Value> = input
        .history
        .iter()
        .filter_map(message_to_content)
        .collect();
    if !input.attachments.is_empty()
        && let Some(last) = contents.last_mut()
        && last.get("role").and_then(Value::as_str) == Some("user")
        && let Some(parts) = last.get_mut("parts").and_then(Value::as_array_mut)
    {
        parts.extend(input.attachments);
    }
    let declarations = tools.declarations();
    let model = input.mode.model();
    let mut wrote_any_text = false;

    for _round in 0..MAX_TOOL_ROUNDS {
        if *cancel.borrow() {
            return TurnOutcome::Cancelled;
        }
        let body = build_request_body(&input.instruction, &contents, &declarations, input.mode);
        let parts = match stream_round(
            vertex,
            model,
            &body,
            &mut cancel,
            &mut wrote_any_text,
            &mut on_update,
        )
        .await
        {
            RoundResult::Parts(p) => p,
            RoundResult::Cancelled => return TurnOutcome::Cancelled,
            RoundResult::Failed(err) => return TurnOutcome::Failed(err),
        };
        let model_parts: Vec<Value> = parts
            .iter()
            .filter(|p| p.get("thought").and_then(Value::as_bool) != Some(true))
            .cloned()
            .collect();
        contents.push(json!({ "role": "model", "parts": model_parts }));
        let calls: Vec<Value> = parts
            .iter()
            .filter_map(|p| p.get("functionCall").cloned())
            .collect();
        if calls.is_empty() {
            return if wrote_any_text {
                TurnOutcome::Completed
            } else {
                TurnOutcome::Failed("Friday returned no answer".to_owned())
            };
        }
        let Some(responses) = execute_tool_calls(tools, calls, &mut cancel, &mut on_update).await
        else {
            return TurnOutcome::Cancelled;
        };
        contents.push(json!({ "role": "user", "parts": responses }));
        on_update(TurnUpdate::Action(String::new()));
        if wrote_any_text {
            on_update(TurnUpdate::TextDelta("\n\n".to_owned()));
        }
    }
    if wrote_any_text {
        TurnOutcome::Completed
    } else {
        TurnOutcome::Failed("Friday returned no answer".to_owned())
    }
}
