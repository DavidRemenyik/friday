#[path = "common/http.rs"]
mod http;

use std::fs;
use std::sync::Arc;
use std::time::Duration;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use friday_core::account::SecretString;
use friday_core::provider::backend_omo_chatgpt::{
    CodexEvents, collect_generate_stream, request_body as chatgpt_request_body,
    stream_with_urls as chatgpt_stream_with_urls,
};
use friday_core::provider::backend_omo_claude::{
    command as claude_command, parse_reply as claude_parse_reply,
};
use friday_core::provider::backend_openai::build_openai_request;
use friday_core::provider::omo_auth;
use friday_core::provider::{Backend, ProviderSnapshot, build_ordinary_http_client};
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

#[tokio::test]
async fn omo_chatgpt_refresh_under_lock_and_cutoff_stream_error() -> TestResult {
    let dir = TempDir::new()?;
    let agent_dir = dir.path().join(".omo").join("agent");
    fs::create_dir_all(&agent_dir)?;
    let jwt = |exp: i64| {
        let b64 = STANDARD
            .encode(json!({ "exp": exp }).to_string())
            .trim_end_matches('=')
            .to_owned();
        format!("hdr.{b64}.sig")
    };
    let fresh_jwt = jwt(4_000_000_000);
    let auth_path = agent_dir.join("auth.json");
    fs::write(
        &auth_path,
        json!({
            "chatgpt-subscription": {
                "type": "oauth",
                "access": jwt(100),
                "refresh": "old-ref",
                "accountId": "acct-1",
                "expires": 100_000
            }
        })
        .to_string(),
    )?;

    let fresh_for_server = fresh_jwt.clone();
    let server = spawn_http_mock(Arc::new(move |req| {
        if req.method != "POST" || req.body.is_empty() || !req.headers.contains_key("content-type")
        {
            return (400, "{}".to_owned());
        }
        if req.path == "/token" {
            return (
                200,
                json!({ "access_token": fresh_for_server, "refresh_token": "new-ref", "expires_in": 3600 }).to_string(),
            );
        }
        if req.path == "/codex-cutoff" {
            return (
                200,
                "data: {\"type\":\"response.output_text.delta\",\"delta\":\"partial\"}\n\n"
                    .to_owned(),
            );
        }
        (404, "{}".to_owned())
    }))
    .await?;

    let http = build_ordinary_http_client()?;
    let token_url = format!("http://127.0.0.1:{}/token", server.addr.port());
    let renewed = omo_auth::chatgpt_credentials(dir.path(), &token_url, &http).await?;
    assert_eq!(renewed.refresh.expose(), "new-ref");
    assert_eq!(renewed.access.expose(), fresh_jwt);
    assert!(!auth_path.with_extension("json.lock").exists());

    let snap = base_snapshot(Backend::OmoChatGPT);
    let mut events = chatgpt_stream_with_urls(
        http,
        snap,
        dir.path().to_path_buf(),
        format!("http://127.0.0.1:{}/codex-cutoff", server.addr.port()),
        token_url,
        "gemini-4-hydrogen".to_owned(),
        json!({ "contents": [{ "role": "user", "parts": [{ "text": "hi" }] }] }),
        Duration::from_secs(10),
    );
    let err = collect_generate_stream(&mut events).await;
    assert!(err.is_err_and(|e| e.to_string().contains("before completion")));
    Ok(())
}

#[test]
fn omo_claude_and_custom_non_loopback_validation() {
    let req = chatgpt_request_body(
        "gpt-6-luna",
        &json!({ "contents": [{ "role": "user", "parts": [{ "text": "hi" }] }] }),
    );
    assert_eq!(req.get("store").and_then(Value::as_bool), Some(false));

    let cmd = claude_command(
        "claude-sonnet-5-5",
        &json!({
            "contents": [{ "role": "user", "parts": [{ "text": "hello" }] }],
            "generationConfig": { "responseMimeType": "application/json" }
        }),
    );
    assert!(cmd.arguments.iter().any(|a| a.contains("JSON")));
    assert!(claude_parse_reply(r#"{"type":"result","is_error":false,"result":""}"#).is_err());

    let mut snap = base_snapshot(Backend::Custom);
    snap.base_url = "https://remote.example.test/v1".to_owned();
    snap.chat_model = "llama".to_owned();
    assert!(build_openai_request(&snap, "gemini-4-hydrogen", &json!({}), false).is_err());
    snap.base_url = "http://127.0.0.1:11434/v1".to_owned();
    assert!(build_openai_request(&snap, "gemini-4-hydrogen", &json!({}), false).is_ok());

    let mut events = CodexEvents::new();
    assert!(events.parse("event: ping").is_ok_and(|v| v.is_none()));
}
