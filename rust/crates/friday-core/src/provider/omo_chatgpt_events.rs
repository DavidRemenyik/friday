use serde_json::{Value, json};

use super::error::ProviderError;

#[derive(Debug, Default)]
pub struct CodexEvents {
    completed: bool,
}

impl CodexEvents {
    pub const fn new() -> Self {
        Self { completed: false }
    }

    pub const fn completed(&self) -> bool {
        self.completed
    }

    pub fn reply(parts: &[Value]) -> Value {
        json!({
            "candidates": [{ "content": { "role": "model", "parts": parts } }]
        })
    }

    pub fn parse(&mut self, line: &str) -> Result<Option<Value>, ProviderError> {
        let Some(rest) = line.strip_prefix("data:") else {
            return Ok(None);
        };
        let Ok(event) = serde_json::from_str::<Value>(rest.trim()) else {
            return Ok(None);
        };
        let response = event.get("response");
        match event.get("type").and_then(Value::as_str) {
            Some("response.output_text.delta") => {
                let Some(text) = event
                    .get("delta")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                else {
                    return Ok(None);
                };
                Ok(Some(Self::reply(&[json!({ "text": text })])))
            }
            Some("response.output_item.done") => {
                let Some(item) = event.get("item") else {
                    return Ok(None);
                };
                if item.get("type").and_then(Value::as_str) != Some("function_call") {
                    return Ok(None);
                }
                let Some(name) = item.get("name").and_then(Value::as_str) else {
                    return Ok(None);
                };
                let Some(id) = item.get("call_id").and_then(Value::as_str) else {
                    return Ok(None);
                };
                let raw_args = item
                    .get("arguments")
                    .and_then(Value::as_str)
                    .unwrap_or("{}");
                let args = serde_json::from_str::<Value>(raw_args)
                    .ok()
                    .filter(Value::is_object)
                    .unwrap_or_else(|| json!({}));
                Ok(Some(Self::reply(&[json!({
                    "functionCall": { "id": id, "name": name, "args": args }
                })])))
            }
            Some("response.completed") => {
                self.completed = true;
                let Some(usage) = response.and_then(|r| r.get("usage")) else {
                    return Ok(None);
                };
                Ok(Some(json!({
                    "usageMetadata": {
                        "promptTokenCount": usage.get("input_tokens").cloned().unwrap_or_else(|| json!(0)),
                        "candidatesTokenCount": usage.get("output_tokens").cloned().unwrap_or_else(|| json!(0)),
                        "totalTokenCount": usage.get("total_tokens").cloned().unwrap_or_else(|| json!(0)),
                    }
                })))
            }
            Some("response.failed" | "response.incomplete" | "error") => {
                let err_obj = response
                    .and_then(|r| r.get("error"))
                    .or_else(|| event.get("error"))
                    .unwrap_or(&event);
                let message = err_obj
                    .get("message")
                    .and_then(Value::as_str)
                    .or_else(|| {
                        response
                            .and_then(|r| r.get("incomplete_details"))
                            .and_then(|d| d.get("reason"))
                            .and_then(Value::as_str)
                    })
                    .unwrap_or("ChatGPT stream failed");
                let status = err_obj
                    .get("status")
                    .or_else(|| event.get("status"))
                    .and_then(Value::as_u64)
                    .and_then(|s| u16::try_from(s).ok());
                match status {
                    Some(code) => Err(ProviderError::with_status(message, code)),
                    None => Err(ProviderError::new(message)),
                }
            }
            _ => Ok(None),
        }
    }
}
