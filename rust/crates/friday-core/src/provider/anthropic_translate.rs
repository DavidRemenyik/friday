use friday_setup::prompts;
use serde_json::{Map, Value, json};

use super::error::ProviderError;
use super::url_policy::normalize_schema;

pub fn anthropic_request_body(model: &str, gemini: &Value, stream: bool) -> Value {
    let mut system_text = gemini
        .get("systemInstruction")
        .and_then(|s| s.get("parts"))
        .and_then(Value::as_array)
        .map(|parts| {
            parts
                .iter()
                .filter_map(|p| p.get("text").and_then(Value::as_str))
                .collect::<Vec<_>>()
                .join("\n")
        })
        .unwrap_or_default();
    if gemini
        .get("generationConfig")
        .and_then(|g| g.get("responseMimeType"))
        .and_then(Value::as_str)
        == Some("application/json")
    {
        if system_text.is_empty() {
            prompts::STRUCTURED_TEXT.clone_into(&mut system_text);
        } else {
            system_text.push_str("\n\n");
            system_text.push_str(prompts::STRUCTURED_TEXT);
        }
    }

    let messages = build_messages(gemini);
    let max_tokens = gemini
        .get("generationConfig")
        .and_then(|g| g.get("maxOutputTokens"))
        .and_then(Value::as_i64)
        .unwrap_or(8192);
    let mut req = Map::new();
    req.insert("model".to_owned(), Value::String(model.to_owned()));
    req.insert("max_tokens".to_owned(), Value::from(max_tokens));
    req.insert("messages".to_owned(), Value::Array(messages));
    if !system_text.is_empty() {
        req.insert("system".to_owned(), Value::String(system_text));
    }
    if stream {
        req.insert("stream".to_owned(), Value::Bool(true));
    }
    let declarations: Vec<&Value> = gemini
        .get("tools")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|t| t.get("functionDeclarations").and_then(Value::as_array))
        .flatten()
        .collect();
    if !declarations.is_empty() {
        let tools: Vec<Value> = declarations
            .into_iter()
            .map(|decl| {
                let mut tool = Map::new();
                tool.insert(
                    "name".to_owned(),
                    decl.get("name").cloned().unwrap_or_else(|| json!("")),
                );
                if let Some(desc) = decl.get("description").and_then(Value::as_str) {
                    tool.insert("description".to_owned(), Value::String(desc.to_owned()));
                }
                let schema = decl.get("parameters").map_or_else(
                    || json!({ "type": "object", "properties": {} }),
                    normalize_schema,
                );
                tool.insert("input_schema".to_owned(), schema);
                Value::Object(tool)
            })
            .collect();
        req.insert("tools".to_owned(), Value::Array(tools));
    }
    Value::Object(req)
}

fn build_messages(gemini: &Value) -> Vec<Value> {
    let mut messages: Vec<Value> = Vec::new();
    let mut call_seq: usize = 0;
    let Some(contents) = gemini.get("contents").and_then(Value::as_array) else {
        return messages;
    };
    for content in contents {
        let role = content
            .get("role")
            .and_then(Value::as_str)
            .unwrap_or("user");
        let parts = content
            .get("parts")
            .and_then(Value::as_array)
            .map_or(&[][..], Vec::as_slice);
        if role == "model" {
            let mut blocks = Vec::new();
            for part in parts {
                if let Some(text) = part.get("text").and_then(Value::as_str)
                    && !text.is_empty()
                    && part.get("thought").and_then(Value::as_bool) != Some(true)
                {
                    blocks.push(json!({ "type": "text", "text": text }));
                } else if let Some(call) = part.get("functionCall") {
                    call_seq = call_seq.saturating_add(1);
                    let name = call.get("name").and_then(Value::as_str).unwrap_or("");
                    let id = call
                        .get("id")
                        .and_then(Value::as_str)
                        .filter(|s| !s.is_empty())
                        .map_or_else(|| format!("toolu_{call_seq}_{name}"), str::to_owned);
                    let input = call
                        .get("args")
                        .filter(|v| v.is_object())
                        .cloned()
                        .unwrap_or_else(|| json!({}));
                    blocks.push(json!({
                        "type": "tool_use",
                        "id": id,
                        "name": name,
                        "input": input,
                    }));
                }
            }
            append_message(&mut messages, "assistant", blocks);
        } else {
            let mut blocks = Vec::new();
            for part in parts {
                if let Some(resp) = part.get("functionResponse") {
                    let name = resp.get("name").and_then(Value::as_str).unwrap_or("");
                    let id = resp
                        .get("id")
                        .and_then(Value::as_str)
                        .filter(|s| !s.is_empty())
                        .map_or_else(|| format!("toolu_{name}"), str::to_owned);
                    let payload = resp.get("response").cloned().unwrap_or_else(|| json!({}));
                    let text = serde_json::to_string(&payload).unwrap_or_else(|_| "{}".to_owned());
                    blocks.push(json!({
                        "type": "tool_result",
                        "tool_use_id": id,
                        "content": text,
                    }));
                } else if let Some(text) = part.get("text").and_then(Value::as_str)
                    && !text.is_empty()
                {
                    blocks.push(json!({ "type": "text", "text": text }));
                } else if let Some(inline) = part.get("inlineData")
                    && let Some(mime) = inline.get("mimeType").and_then(Value::as_str)
                    && let Some(data) = inline.get("data").and_then(Value::as_str)
                {
                    if mime.starts_with("image/") {
                        blocks.push(json!({
                            "type": "image",
                            "source": { "type": "base64", "media_type": mime, "data": data }
                        }));
                    } else {
                        blocks.push(json!({
                            "type": "text",
                            "text": format!("[Attached {mime} file]")
                        }));
                    }
                }
            }
            append_message(&mut messages, "user", blocks);
        }
    }
    messages
}

fn append_message(messages: &mut Vec<Value>, role: &str, blocks: Vec<Value>) {
    if blocks.is_empty() {
        return;
    }
    if let Some(last) = messages.last_mut()
        && last.get("role").and_then(Value::as_str) == Some(role)
        && let Some(existing) = last.get_mut("content").and_then(Value::as_array_mut)
    {
        existing.extend(blocks);
        return;
    }
    messages.push(json!({ "role": role, "content": blocks }));
}

pub fn anthropic_response_to_gemini(reply: &Value) -> Result<Value, ProviderError> {
    if let Some(err) = reply.get("error").and_then(Value::as_object) {
        let msg = err
            .get("message")
            .and_then(Value::as_str)
            .unwrap_or("Anthropic request failed");
        return Err(ProviderError::new(msg));
    }
    let mut parts: Vec<Value> = Vec::new();
    if let Some(blocks) = reply.get("content").and_then(Value::as_array) {
        for (idx, block) in blocks.iter().enumerate() {
            match block.get("type").and_then(Value::as_str) {
                Some("thinking") => {
                    if let Some(text) = block.get("thinking").and_then(Value::as_str)
                        && !text.is_empty()
                    {
                        parts.push(json!({ "text": text, "thought": true }));
                    }
                }
                Some("text") => {
                    if let Some(text) = block.get("text").and_then(Value::as_str)
                        && !text.is_empty()
                    {
                        parts.push(json!({ "text": text }));
                    }
                }
                Some("tool_use") => {
                    let name = block.get("name").and_then(Value::as_str).unwrap_or("");
                    let id = block
                        .get("id")
                        .and_then(Value::as_str)
                        .map_or_else(|| format!("toolu_{idx}_{name}"), str::to_owned);
                    let args = block
                        .get("input")
                        .filter(|v| v.is_object())
                        .cloned()
                        .unwrap_or_else(|| json!({}));
                    parts.push(json!({
                        "functionCall": { "id": id, "name": name, "args": args }
                    }));
                }
                _ => {}
            }
        }
    }
    Ok(json!({
        "candidates": [{ "content": { "role": "model", "parts": parts } }]
    }))
}
