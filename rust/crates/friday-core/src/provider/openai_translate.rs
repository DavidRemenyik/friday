use serde_json::{Map, Value, json};

use super::url_policy::{normalize_schema, reasoning_effort};

pub use super::openai_reply::openai_response_to_gemini;

pub fn openai_request_body(model: &str, gemini: &Value, stream: bool) -> Value {
    let mut messages: Vec<Value> = Vec::new();
    if let Some(sys_parts) = gemini
        .get("systemInstruction")
        .and_then(|s| s.get("parts"))
        .and_then(Value::as_array)
    {
        let sys = sys_parts
            .iter()
            .filter_map(|p| p.get("text").and_then(Value::as_str))
            .collect::<Vec<_>>()
            .join("\n");
        if !sys.is_empty() {
            messages.push(json!({ "role": "system", "content": sys }));
        }
    }

    let mut call_seq: usize = 0;
    if let Some(contents) = gemini.get("contents").and_then(Value::as_array) {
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
                push_model_message(&mut messages, parts, &mut call_seq);
            } else {
                push_user_or_tool_messages(&mut messages, parts);
            }
        }
    }

    let mut req = Map::new();
    req.insert("model".to_owned(), Value::String(model.to_owned()));
    req.insert("messages".to_owned(), Value::Array(messages));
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
                let mut fn_obj = Map::new();
                fn_obj.insert(
                    "name".to_owned(),
                    decl.get("name").cloned().unwrap_or_else(|| json!("")),
                );
                if let Some(desc) = decl.get("description").and_then(Value::as_str) {
                    fn_obj.insert("description".to_owned(), Value::String(desc.to_owned()));
                }
                let params = decl.get("parameters").map_or_else(
                    || json!({ "type": "object", "properties": {} }),
                    normalize_schema,
                );
                fn_obj.insert("parameters".to_owned(), params);
                json!({ "type": "function", "function": Value::Object(fn_obj) })
            })
            .collect();
        req.insert("tools".to_owned(), Value::Array(tools));
    }

    let effort = reasoning_effort(model);
    if let Some(gen_cfg) = gemini.get("generationConfig").and_then(Value::as_object) {
        if gen_cfg.get("responseMimeType").and_then(Value::as_str) == Some("application/json") {
            req.insert(
                "response_format".to_owned(),
                json!({ "type": "json_object" }),
            );
        }
        if let Some(max) = gen_cfg.get("maxOutputTokens").and_then(Value::as_i64) {
            let key = if effort.is_none() {
                "max_tokens"
            } else {
                "max_completion_tokens"
            };
            req.insert(key.to_owned(), Value::from(max));
        }
    }
    if let Some(effort_val) = effort {
        req.insert(
            "reasoning_effort".to_owned(),
            Value::String(effort_val.to_owned()),
        );
    }
    Value::Object(req)
}

fn push_model_message(messages: &mut Vec<Value>, parts: &[Value], call_seq: &mut usize) {
    let text: String = parts
        .iter()
        .filter(|p| p.get("thought").and_then(Value::as_bool) != Some(true))
        .filter_map(|p| p.get("text").and_then(Value::as_str))
        .collect();
    let calls: Vec<&Value> = parts.iter().filter_map(|p| p.get("functionCall")).collect();
    let mut msg = Map::new();
    msg.insert("role".to_owned(), Value::String("assistant".to_owned()));
    if !text.is_empty() {
        msg.insert("content".to_owned(), Value::String(text));
    } else if calls.is_empty() {
        msg.insert("content".to_owned(), Value::String(String::new()));
    }
    if !calls.is_empty() {
        let tool_calls: Vec<Value> = calls
            .into_iter()
            .map(|call| {
                *call_seq = call_seq.saturating_add(1);
                let name = call.get("name").and_then(Value::as_str).unwrap_or("");
                let id = call
                    .get("id")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .map_or_else(|| format!("call_{call_seq}_{name}"), str::to_owned);
                let args = call.get("args").cloned().unwrap_or_else(|| json!({}));
                let args_str = serde_json::to_string(&args).unwrap_or_else(|_| "{}".to_owned());
                json!({
                    "id": id,
                    "type": "function",
                    "function": { "name": name, "arguments": args_str }
                })
            })
            .collect();
        msg.insert("tool_calls".to_owned(), Value::Array(tool_calls));
    }
    messages.push(Value::Object(msg));
}

fn push_user_or_tool_messages(messages: &mut Vec<Value>, parts: &[Value]) {
    let responses: Vec<&Value> = parts
        .iter()
        .filter_map(|p| p.get("functionResponse"))
        .collect();
    if !responses.is_empty() {
        let mut pictures: Vec<Value> = Vec::new();
        for resp in responses {
            let name = resp.get("name").and_then(Value::as_str).unwrap_or("");
            let id = resp
                .get("id")
                .and_then(Value::as_str)
                .filter(|s| !s.is_empty())
                .map_or_else(|| format!("call_{name}"), str::to_owned);
            let payload = resp.get("response").cloned().unwrap_or_else(|| json!({}));
            let text = serde_json::to_string(&payload).unwrap_or_else(|_| "{}".to_owned());
            messages.push(json!({
                "role": "tool",
                "tool_call_id": id,
                "content": text,
            }));
            if let Some(sub_parts) = resp.get("parts").and_then(Value::as_array) {
                for part in sub_parts {
                    if let Some(inline) = part.get("inlineData")
                        && let Some(mime) = inline.get("mimeType").and_then(Value::as_str)
                        && mime.starts_with("image/")
                        && let Some(data) = inline.get("data").and_then(Value::as_str)
                    {
                        pictures.push(json!({
                            "type": "image_url",
                            "image_url": { "url": format!("data:{mime};base64,{data}") }
                        }));
                    }
                }
            }
        }
        if !pictures.is_empty() {
            let mut content =
                vec![json!({ "type": "text", "text": "Screenshot after that action:" })];
            content.extend(pictures);
            messages.push(json!({ "role": "user", "content": content }));
        }
        return;
    }

    let mut items: Vec<Value> = Vec::new();
    for part in parts {
        if let Some(text) = part.get("text").and_then(Value::as_str)
            && !text.is_empty()
        {
            items.push(json!({ "type": "text", "text": text }));
        } else if let Some(inline) = part.get("inlineData")
            && let Some(mime) = inline.get("mimeType").and_then(Value::as_str)
            && let Some(data) = inline.get("data").and_then(Value::as_str)
        {
            if mime.starts_with("image/") {
                items.push(json!({
                    "type": "image_url",
                    "image_url": { "url": format!("data:{mime};base64,{data}") }
                }));
            } else {
                items.push(json!({ "type": "text", "text": format!("[Attached {mime} file]") }));
            }
        }
    }
    if items.len() == 1
        && let Some(single) = items
            .first()
            .and_then(|item| item.get("text"))
            .and_then(Value::as_str)
    {
        messages.push(json!({ "role": "user", "content": single }));
    } else if !items.is_empty() {
        messages.push(json!({ "role": "user", "content": items }));
    }
}
