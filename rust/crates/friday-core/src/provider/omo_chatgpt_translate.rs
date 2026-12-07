use std::collections::BTreeMap;

use friday_setup::prompts;
use serde_json::{Map, Value, json};

use super::openai_translate::openai_request_body;

pub use super::omo_chatgpt_events::CodexEvents;

pub fn request_body(model: &str, gemini: &Value) -> Value {
    let translated = openai_request_body(model, gemini, true);
    let (instructions, input) = translate_messages(&translated);

    let tools: Vec<Value> = translated
        .get("tools")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|tool| {
            let mut fn_obj = tool.get("function")?.as_object()?.clone();
            fn_obj.insert("type".to_owned(), Value::String("function".to_owned()));
            fn_obj.insert("strict".to_owned(), Value::Bool(false));
            Some(Value::Object(fn_obj))
        })
        .collect();

    let mut body = Map::new();
    body.insert("model".to_owned(), Value::String(model.to_owned()));
    body.insert("instructions".to_owned(), Value::String(instructions));
    body.insert("input".to_owned(), Value::Array(input));
    body.insert("tools".to_owned(), Value::Array(tools));
    body.insert("tool_choice".to_owned(), Value::String("auto".to_owned()));
    body.insert("store".to_owned(), Value::Bool(false));
    body.insert("stream".to_owned(), Value::Bool(true));
    if let Some(format) = translated.get("response_format") {
        body.insert("text".to_owned(), json!({ "format": format }));
    }
    Value::Object(body)
}

fn translate_messages(translated: &Value) -> (String, Vec<Value>) {
    let mut input: Vec<Value> = Vec::new();
    let mut instructions = prompts::SUBSCRIPTION_INSTRUCTIONS.to_owned();
    let mut pending: BTreeMap<String, Vec<String>> = BTreeMap::new();

    let Some(messages) = translated.get("messages").and_then(Value::as_array) else {
        return (instructions, input);
    };
    for message in messages {
        match message.get("role").and_then(Value::as_str) {
            Some("system") => {
                if let Some(content) = message.get("content").and_then(Value::as_str) {
                    content.clone_into(&mut instructions);
                }
            }
            Some("tool") => {
                let Some(id) = message.get("tool_call_id").and_then(Value::as_str) else {
                    continue;
                };
                let name = pending
                    .iter()
                    .find(|(_, ids)| ids.iter().any(|candidate| candidate == id))
                    .map_or_else(
                        || id.strip_prefix("call_").unwrap_or(id).to_owned(),
                        |(k, _)| k.clone(),
                    );
                let matched = pending
                    .get(&name)
                    .and_then(|ids| {
                        ids.iter()
                            .find(|c| c.as_str() == id)
                            .or_else(|| ids.first())
                            .cloned()
                    })
                    .unwrap_or_else(|| id.to_owned());
                if let Some(ids) = pending.get_mut(&name) {
                    ids.retain(|c| c != &matched);
                }
                let output = message
                    .get("content")
                    .cloned()
                    .unwrap_or_else(|| json!("{}"));
                input.push(json!({
                    "type": "function_call_output",
                    "call_id": matched,
                    "output": output,
                }));
            }
            Some(role @ ("assistant" | "user")) => {
                push_role_message(role, message, &mut pending, &mut input);
            }
            _ => {}
        }
    }
    (instructions, input)
}

fn push_role_message(
    role: &str,
    message: &Value,
    pending: &mut BTreeMap<String, Vec<String>>,
    input: &mut Vec<Value>,
) {
    let text_type = if role == "assistant" {
        "output_text"
    } else {
        "input_text"
    };
    let mut content: Vec<Value> = Vec::new();
    if let Some(text) = message.get("content").and_then(Value::as_str)
        && !text.is_empty()
    {
        content.push(json!({ "type": text_type, "text": text }));
    }
    if let Some(parts) = message.get("content").and_then(Value::as_array) {
        for part in parts {
            if let Some(text) = part.get("text").and_then(Value::as_str) {
                content.push(json!({ "type": text_type, "text": text }));
            }
            if let Some(url) = part
                .get("image_url")
                .and_then(|img| img.get("url"))
                .and_then(Value::as_str)
            {
                content.push(json!({
                    "type": "input_image",
                    "image_url": url,
                    "detail": "auto",
                }));
            }
        }
    }
    if !content.is_empty() {
        input.push(json!({ "type": "message", "role": role, "content": content }));
    }
    if let Some(calls) = message.get("tool_calls").and_then(Value::as_array) {
        for call in calls {
            let Some(id) = call.get("id").and_then(Value::as_str) else {
                continue;
            };
            let Some(fn_obj) = call.get("function") else {
                continue;
            };
            let Some(name) = fn_obj.get("name").and_then(Value::as_str) else {
                continue;
            };
            pending
                .entry(name.to_owned())
                .or_default()
                .push(id.to_owned());
            let args = fn_obj
                .get("arguments")
                .cloned()
                .unwrap_or_else(|| json!("{}"));
            input.push(json!({
                "type": "function_call",
                "call_id": id,
                "name": name,
                "arguments": args,
            }));
        }
    }
}
