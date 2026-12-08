use serde_json::{Map, Value, json};

use super::types::{ChatMessage, ChatMode, ChatRole};

pub const FORMATS_PROMPT: &str = r#"When it helps the answer, you may use a diagram in a ```mermaid block, math as $$...$$ or \( ... \), or a chart as a ```chart block holding JSON like {"type":"bar|line|pie","title":"...","x":["..."],"series":[{"name":"...","values":[1,2]}]}. You can search the web, and create_image makes a picture."#;

pub(super) fn message_to_content(message: &ChatMessage) -> Option<Value> {
    let mut parts: Vec<Value> = Vec::new();
    for image in &message.images {
        parts.push(json!({ "inlineData": { "mimeType": "image/jpeg", "data": image } }));
    }
    for file in &message.files {
        if !file.data.is_empty() {
            parts.push(json!({ "inlineData": { "mimeType": file.mime, "data": file.data } }));
        }
    }
    if !message.text.is_empty() {
        parts.push(json!({ "text": message.text }));
    }
    if parts.is_empty() {
        return None;
    }
    let role = match message.role {
        ChatRole::User => "user",
        ChatRole::Friday => "model",
    };
    Some(json!({ "role": role, "parts": parts }))
}

pub(super) fn build_request_body(
    instruction: &str,
    contents: &[Value],
    declarations: &[Value],
    mode: ChatMode,
) -> Value {
    let mut thinking = Map::new();
    let level = match mode {
        ChatMode::Fast => "low",
        ChatMode::Thinking => "high",
    };
    thinking.insert("thinkingLevel".to_owned(), Value::String(level.to_owned()));
    if mode == ChatMode::Thinking {
        thinking.insert("includeThoughts".to_owned(), Value::Bool(true));
    }
    json!({
        "systemInstruction": { "parts": [{ "text": format!("{instruction}\n\n{FORMATS_PROMPT}") }] },
        "contents": contents,
        "generationConfig": { "thinkingConfig": Value::Object(thinking) },
        "tools": [{ "googleSearch": {} }, { "functionDeclarations": declarations }],
        "toolConfig": { "includeServerSideToolInvocations": true },
    })
}
