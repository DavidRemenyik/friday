use serde_json::{Value, json};

use super::error::ProviderError;
use super::openai_content::OpenAIContent;

pub fn openai_response_to_gemini(reply: &Value) -> Result<Value, ProviderError> {
    if let Some(err) = reply.get("error").and_then(Value::as_object) {
        let msg = err
            .get("message")
            .and_then(Value::as_str)
            .unwrap_or("API request failed");
        return Err(ProviderError::new(msg));
    }
    let message = reply
        .get("choices")
        .and_then(Value::as_array)
        .and_then(|c| c.first())
        .and_then(|c| c.get("message"))
        .and_then(Value::as_object);
    let mut parts: Vec<Value> = Vec::new();
    if let Some(msg) = message {
        if let Some(reasoning) = msg
            .get("reasoning_content")
            .and_then(Value::as_str)
            .or_else(|| msg.get("reasoning").and_then(Value::as_str))
            && !reasoning.is_empty()
        {
            parts.push(json!({ "text": reasoning, "thought": true }));
        }
        let mut filter = OpenAIContent::new();
        let raw_content = msg.get("content").and_then(Value::as_str).unwrap_or("");
        let text = format!("{}{}", filter.push(raw_content), filter.finish());
        if !text.is_empty() {
            parts.push(json!({ "text": text }));
        }
        let tool_calls = msg
            .get("tool_calls")
            .and_then(Value::as_array)
            .map_or(&[][..], Vec::as_slice);
        if tool_calls.is_empty() {
            parts.extend(OpenAIContent::calls(filter.markup()));
        }
        for (idx, call) in tool_calls.iter().enumerate() {
            let fn_obj = call.get("function");
            let name = fn_obj
                .and_then(|f| f.get("name"))
                .and_then(Value::as_str)
                .unwrap_or("");
            let id = call
                .get("id")
                .and_then(Value::as_str)
                .map_or_else(|| format!("call_{idx}_{name}"), str::to_owned);
            let raw_args = fn_obj
                .and_then(|f| f.get("arguments"))
                .and_then(Value::as_str)
                .unwrap_or("{}");
            let args = serde_json::from_str::<Value>(raw_args)
                .ok()
                .filter(Value::is_object)
                .unwrap_or_else(|| json!({}));
            parts.push(json!({
                "functionCall": { "id": id, "name": name, "args": args }
            }));
        }
    }
    Ok(json!({
        "candidates": [{ "content": { "role": "model", "parts": parts } }]
    }))
}
