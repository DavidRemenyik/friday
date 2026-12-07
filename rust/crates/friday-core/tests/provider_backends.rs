#[path = "common/http.rs"]
mod http;

use std::sync::Arc;
use std::time::Duration;

use friday_core::account::SecretString;
use friday_core::model;
use friday_core::provider::backend_anthropic::{
    anthropic_request_body, anthropic_response_to_gemini,
};
use friday_core::provider::backend_openai::web_search;
use friday_core::provider::openai_translate::{openai_request_body, openai_response_to_gemini};
use friday_core::provider::{
    Backend, DispatchContext, ProviderSnapshot, build_ordinary_http_client, generate_with_snapshot,
};
use http::spawn_http_mock;
use serde_json::{Value, json};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn base_snapshot(backend: Backend) -> ProviderSnapshot {
    ProviderSnapshot {
        backend,
        gemini_key: SecretString::new(""),
        text_key: SecretString::new(""),
        base_url: String::new(),
        chat_model: String::new(),
        fast_model: String::new(),
        live_model: "gemini-4-live".to_owned(),
        gemini_base: String::new(),
        gemini_live_base: String::new(),
        openai_base: String::new(),
        openrouter_base: String::new(),
        anthropic_base: String::new(),
        endpoint: None,
    }
}

#[test]
fn openai_and_anthropic_request_reply_fixtures() -> TestResult {
    let gemini_req = json!({
        "systemInstruction": { "parts": [{ "text": "Line 1" }, { "text": "Line 2" }] },
        "contents": [
            { "role": "user", "parts": [{ "text": "Look" }, { "inlineData": { "mimeType": "image/png", "data": "AA==" } }] },
            { "role": "user", "parts": [{ "text": "More" }] },
            { "role": "model", "parts": [{ "text": "Hidden", "thought": true }, { "functionCall": { "name": "ping", "args": { "x": 1 } } }] },
            { "role": "user", "parts": [{ "functionResponse": { "name": "ping", "response": { "ok": true } } }] }
        ],
        "tools": [{ "functionDeclarations": [{ "name": "ping", "parameters": { "type": "OBJECT", "properties": { "x": { "type": "INTEGER" } } } }] }],
        "generationConfig": { "responseMimeType": "application/json", "maxOutputTokens": 64 }
    });
    let oa = openai_request_body("gpt-5.4-mini", &gemini_req, false);
    assert_eq!(
        oa.get("reasoning_effort").and_then(Value::as_str),
        Some("none")
    );
    assert_eq!(
        oa.get("max_completion_tokens").and_then(Value::as_i64),
        Some(64)
    );
    assert_eq!(
        oa.pointer("/tools/0/function/parameters/properties/x/type")
            .and_then(Value::as_str),
        Some("integer")
    );

    let an = anthropic_request_body("claude-sonnet-4-5", &gemini_req, false);
    assert_eq!(an.get("max_tokens").and_then(Value::as_i64), Some(64));
    assert!(
        an.get("system")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("Line 1\nLine 2") && s.contains("JSON"))
    );
    let an_msgs = an
        .get("messages")
        .and_then(Value::as_array)
        .ok_or("missing messages")?;
    assert_eq!(an_msgs.len(), 3);

    let oa_reply = json!({
        "choices": [{ "message": { "content": "<think>secret</think>Hi<tool_call><function=go><parameter=n>3</parameter></function></tool_call>" } }]
    });
    let converted = openai_response_to_gemini(&oa_reply)?;
    assert_eq!(model::text(model::content(&converted)), "Hi");
    let parts = model::content(&converted)
        .and_then(|c| c.get("parts"))
        .and_then(Value::as_array)
        .ok_or("parts")?;
    assert_eq!(
        parts
            .get(1)
            .and_then(|p| p.pointer("/functionCall/name"))
            .and_then(Value::as_str),
        Some("go")
    );
    assert_eq!(
        parts
            .get(1)
            .and_then(|p| p.pointer("/functionCall/args/n"))
            .and_then(Value::as_i64),
        Some(3)
    );

    let an_err = anthropic_response_to_gemini(&json!({ "error": { "message": "overloaded" } }));
    assert!(an_err.is_err());
    Ok(())
}

#[tokio::test]
async fn openrouter_headers_and_openai_web_search() -> TestResult {
    let server = spawn_http_mock(Arc::new(|req| {
        if req.method != "POST" || req.body.is_empty() {
            return (400, "{}".to_owned());
        }
        if req.path == "/v1/chat/completions" {
            let ok_headers = req.headers.get("http-referer").map(String::as_str)
                == Some("https://friday.vastveit.dev")
                && req.headers.get("x-title").map(String::as_str) == Some("Friday");
            if !ok_headers {
                return (
                    400,
                    r#"{"error":{"message":"missing openrouter headers"}}"#.to_owned(),
                );
            }
            return (
                200,
                r#"{"choices":[{"message":{"content":"router-ok"}}]}"#.to_owned(),
            );
        }
        if req.path == "/v1/responses" {
            return (
                200,
                json!({
                    "output": [{
                        "type": "message",
                        "content": [{
                            "text": "Oslo is 5C ([src](https://example.test/w)).",
                            "annotations": [{ "url": "https://example.test/w" }]
                        }]
                    }]
                })
                .to_string(),
            );
        }
        (404, "{}".to_owned())
    }))
    .await?;

    let http = build_ordinary_http_client()?;
    let dir = TempDir::new()?;
    let ctx = DispatchContext {
        http: http.clone(),
        account: None,
        user_home: dir.path().to_path_buf(),
        cwd: dir.path().to_path_buf(),
    };
    let mut or_snap = base_snapshot(Backend::OpenRouter);
    or_snap.text_key = SecretString::new("sk-or-fixture");
    or_snap.openrouter_base = format!("http://127.0.0.1:{}/v1", server.addr.port());
    let prompt = json!({ "contents": [{ "role": "user", "parts": [{ "text": "hi" }] }] });
    let reply = generate_with_snapshot(
        &ctx,
        &or_snap,
        "gemini-4-hydrogen",
        &prompt,
        Duration::from_secs(10),
    )
    .await?;
    assert_eq!(model::text(model::content(&reply)), "router-ok");

    let mut openai_snap = base_snapshot(Backend::OpenAI);
    openai_snap.text_key = SecretString::new("sk-oa-fixture");
    openai_snap.openai_base = format!("http://127.0.0.1:{}/v1", server.addr.port());
    let search = web_search(&http, "Oslo weather", &openai_snap).await?;
    assert_eq!(
        search.get("answer").and_then(Value::as_str),
        Some("Oslo is 5C.")
    );
    assert_eq!(
        search.pointer("/sources/0").and_then(Value::as_str),
        Some("https://example.test/w")
    );
    Ok(())
}
