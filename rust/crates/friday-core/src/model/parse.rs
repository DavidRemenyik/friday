use serde_json::Value;

use crate::provider::ProviderError;

pub fn check(reply: &Value, model: &str) -> Result<(), ProviderError> {
    if let Some(err) = reply.get("error").and_then(Value::as_object) {
        let msg = err
            .get("message")
            .and_then(Value::as_str)
            .unwrap_or("unknown error");
        return Err(ProviderError::new(format!("{model}: {msg}")));
    }
    Ok(())
}

pub fn content(reply: &Value) -> Option<&Value> {
    reply
        .get("candidates")
        .and_then(Value::as_array)
        .and_then(|c| c.first())
        .and_then(|c| c.get("content"))
}

pub fn text(content: Option<&Value>) -> String {
    content
        .and_then(|c| c.get("parts"))
        .and_then(Value::as_array)
        .map(|parts| {
            parts
                .iter()
                .filter(|p| p.get("thought").and_then(Value::as_bool) != Some(true))
                .filter_map(|p| p.get("text").and_then(Value::as_str))
                .collect::<String>()
        })
        .unwrap_or_default()
}

pub fn extract_json(raw: &str) -> Option<Value> {
    let trimmed = raw.trim();
    if let Ok(parsed) = serde_json::from_str::<Value>(trimmed)
        && parsed.is_object()
    {
        return Some(parsed);
    }
    let mut cleaned = trimmed;
    if cleaned.starts_with("```") {
        if let Some(nl) = cleaned.find('\n')
            && let Some(after) = cleaned.get(nl.saturating_add(1)..)
        {
            cleaned = after;
        }
        if let Some(fence) = cleaned.rfind("```")
            && let Some(before) = cleaned.get(..fence)
        {
            cleaned = before;
        }
        cleaned = cleaned.trim();
        if let Ok(parsed) = serde_json::from_str::<Value>(cleaned)
            && parsed.is_object()
        {
            return Some(parsed);
        }
    }
    let start = cleaned.find('{')?;
    let end = cleaned.rfind('}')?;
    if start < end
        && let Some(slice) = cleaned.get(start..=end)
        && let Ok(parsed) = serde_json::from_str::<Value>(slice)
        && parsed.is_object()
    {
        return Some(parsed);
    }
    None
}
