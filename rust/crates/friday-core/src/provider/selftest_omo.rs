use std::fs;
use std::path::Path;
use std::time::{Duration, UNIX_EPOCH};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use friday_setup::config::{OMO_CHATGPT_MODEL, OMO_CLAUDE_MODEL};
use serde_json::{Value, json};
use tempfile::TempDir;

use crate::model;

use super::backend_anthropic::anthropic_response_to_gemini;
use super::backend_omo_chatgpt::{CodexEvents, request_body as chatgpt_request_body};
use super::backend_omo_claude::{command as claude_command, parse_reply as claude_parse_reply};
use super::omo_auth::{ChatGPTAuth, claude_config_from_entry, write_chatgpt};
use super::openai_translate::openai_response_to_gemini;

pub(crate) fn check_response_translations() -> bool {
    let oa_reply = json!({
        "choices": [{
            "message": {
                "reasoning_content": "checking",
                "content": "Done.",
                "tool_calls": [{ "id": "call_1", "type": "function", "function": { "name": "open_app", "arguments": "{\"name\":\"Safari\"}" } }]
            }
        }]
    });
    let oa_ok = openai_response_to_gemini(&oa_reply).is_ok_and(|v| has_three_parts(&v, "Done."));
    let an_reply = json!({
        "content": [
            { "type": "thinking", "thinking": "ponder" },
            { "type": "text", "text": "Ready." },
            { "type": "tool_use", "id": "tu_1", "name": "open_app", "input": { "name": "Safari" } }
        ]
    });
    let an_ok =
        anthropic_response_to_gemini(&an_reply).is_ok_and(|v| has_three_parts(&v, "Ready."));
    oa_ok && an_ok
}

fn has_three_parts(v: &Value, expected_text: &str) -> bool {
    model::content(v)
        .and_then(|c| c.get("parts"))
        .and_then(Value::as_array)
        .is_some_and(|p| {
            p.len() == 3
                && p.first()
                    .and_then(|x| x.get("thought"))
                    .and_then(Value::as_bool)
                    == Some(true)
                && p.get(1).and_then(|x| x.get("text")).and_then(Value::as_str)
                    == Some(expected_text)
                && p.get(2)
                    .and_then(|x| x.pointer("/functionCall/name"))
                    .and_then(Value::as_str)
                    == Some("open_app")
        })
}

pub(crate) fn check_omo_chatgpt_fixtures() -> bool {
    check_chatgpt_request_and_stream() && check_chatgpt_auth_write()
}

fn check_chatgpt_request_and_stream() -> bool {
    let body = chatgpt_request_body(
        OMO_CHATGPT_MODEL,
        &json!({
            "systemInstruction": { "parts": [{ "text": "Be brief." }] },
            "contents": [
                { "role": "user", "parts": [{ "text": "Check the weather." }, { "inlineData": { "mimeType": "image/png", "data": "AA==" } }] },
                { "role": "model", "parts": [{ "text": "Checking." }, { "functionCall": { "name": "weather", "args": { "city": "Oslo" } } }] },
                { "role": "user", "parts": [{ "functionResponse": { "name": "weather", "response": { "temp": 1 } } }] }
            ],
            "tools": [{ "functionDeclarations": [{ "name": "weather", "description": "Check weather", "parameters": { "type": "OBJECT" } }] }]
        }),
    );
    let types: Vec<&str> = body
        .get("input")
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(|x| x.get("type")?.as_str()).collect())
        .unwrap_or_default();
    if body.get("instructions").and_then(Value::as_str) != Some("Be brief.")
        || types
            != [
                "message",
                "message",
                "function_call",
                "function_call_output",
            ]
        || body.pointer("/input/2/call_id").and_then(Value::as_str) != Some("call_1_weather")
        || body.pointer("/input/3/call_id").and_then(Value::as_str) != Some("call_1_weather")
        || body.pointer("/tools/0/strict").and_then(Value::as_bool) != Some(false)
    {
        return false;
    }
    let transcript = [
        "event: response.output_text.delta",
        r#"data: {"type":"response.output_text.delta","delta":"All "}"#,
        r#"data: {"type":"response.output_text.delta","delta":"set."}"#,
        r#"data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"call_2_weather","name":"weather","arguments":"{\"city\":\"Oslo\"}"}}"#,
        r#"data: {"type":"response.completed","response":{"usage":{"input_tokens":10,"output_tokens":5,"total_tokens":15}}}"#,
    ];
    let mut events = CodexEvents::new();
    let mut parts = Vec::new();
    let mut total_tokens = None;
    for line in transcript {
        let Ok(parsed) = events.parse(line) else {
            return false;
        };
        if let Some(chunk) = parsed {
            if let Some(arr) = model::content(&chunk)
                .and_then(|c| c.get("parts"))
                .and_then(Value::as_array)
            {
                parts.extend(arr.iter().cloned());
            }
            if let Some(t) = chunk
                .pointer("/usageMetadata/totalTokenCount")
                .and_then(Value::as_i64)
            {
                total_tokens = Some(t);
            }
        }
    }
    if !events.completed()
        || parts.len() != 3
        || model::text(Some(&json!({ "parts": &parts }))) != "All set."
        || total_tokens != Some(15)
    {
        return false;
    }
    let failed = events.parse(
        r#"data: {"type":"response.failed","response":{"error":{"message":"Unavailable","status":503}}}"#,
    );
    failed.is_err_and(|e| e.status() == Some(503))
}

fn check_chatgpt_auth_write() -> bool {
    let Ok(dir) = TempDir::new() else {
        return false;
    };
    let file = dir.path().join("auth.json");
    let now = UNIX_EPOCH + Duration::from_secs(1000);
    let jwt = |exp: i64| {
        let b64 = STANDARD
            .encode(json!({ "exp": exp }).to_string())
            .trim_end_matches('=')
            .to_owned();
        format!("header.{b64}.signature")
    };
    let entry = json!({
        "type": "oauth",
        "access": jwt(970),
        "refresh": "old-refresh",
        "accountId": "fixture",
        "expires": 2_000_000.0,
        "extra": true
    });
    if !ChatGPTAuth::from_entry(Some(&entry)).is_some_and(|a| a.needs_renewal(now)) {
        return false;
    }
    let full = json!({
        "google": { "nested": [{ "chatgpt-subscription": { "x": "}\"" } }, true] },
        "chatgpt-subscription": entry,
        "other": { "opaque": "unchanged" }
    });
    if fs::write(&file, full.to_string()).is_err() {
        return false;
    }
    let Ok(fresh) = write_chatgpt(&file, &jwt(1100), "new-refresh", 3_000_000.0) else {
        return false;
    };
    let Ok(saved_bytes) = fs::read(&file) else {
        return false;
    };
    let Ok(saved) = serde_json::from_slice::<Value>(&saved_bytes) else {
        return false;
    };
    !fresh.needs_renewal(now)
        && fresh.needs_renewal(now + Duration::from_secs(41))
        && fresh.refresh.expose() == "new-refresh"
        && saved.pointer("/other/opaque").and_then(Value::as_str) == Some("unchanged")
        && saved
            .pointer("/chatgpt-subscription/extra")
            .and_then(Value::as_bool)
            == Some(true)
}

pub(crate) fn check_omo_claude_fixtures() -> bool {
    let body = json!({
        "systemInstruction": { "parts": [{ "text": "Be brief." }, { "text": "Use plain English." }] },
        "contents": [
            { "role": "user", "parts": [{ "text": "Hello." }, { "inlineData": { "mimeType": "image/png", "data": "AA==" } }] },
            { "role": "model", "parts": [{ "text": "Hidden", "thought": true }, { "text": "Hi." }] },
            { "role": "user", "parts": [{ "text": "Reply with OK." }] }
        ],
        "tools": [{ "functionDeclarations": [{ "name": "lookup" }] }]
    });
    let call = claude_command(OMO_CLAUDE_MODEL, &body);
    let folder = Path::new("/fixture/omo");
    let entry = json!({
        "type": "oauth",
        "accounts": [{ "dirId": "expired", "signInRequired": true }, { "dirId": "active" }]
    });
    let bad = json!({
        "type": "oauth",
        "accounts": [{ "dirId": "expired", "signInRequired": true }, { "dirId": "../escape" }]
    });
    let expected_path = folder.join("anthropic-subscription-claude").join("active");
    claude_config_from_entry(Some(&entry), folder).as_deref() == Some(expected_path.as_path())
        && claude_config_from_entry(Some(&bad), folder).is_none()
        && call.input == "User: Hello.\nAssistant: Hi.\nUser: Reply with OK."
        && claude_parse_reply(
            r#"{"type":"result","subtype":"success","is_error":false,"result":"OK"}"#,
        )
        .is_ok_and(|v| model::text(model::content(&v)) == "OK")
        && claude_parse_reply(r#"{"type":"result","is_error":true,"result":"Not logged in"}"#)
            .is_err()
}
