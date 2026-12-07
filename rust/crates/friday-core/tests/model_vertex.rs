#[path = "common/http.rs"]
mod http;

use std::collections::BTreeMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use friday_core::memory::{Memory, VertexMemoryModel};
use friday_core::model::{StructuredRequest, ToolExecutor, ToolFuture, Vertex, extract_json};
use friday_core::provider::{Backend, Provider, ProviderConfig, ProviderSettings};
use http::spawn_http_mock;
use serde_json::{Value, json};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn std::error::Error>>;

struct CountingExecutor {
    calls: AtomicUsize,
}

impl ToolExecutor for CountingExecutor {
    fn run<'a>(&'a self, name: &'a str, args: Value) -> ToolFuture<'a> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        let name = name.to_owned();
        Box::pin(async move { json!({ "tool": name, "echo": args }) })
    }
}

#[test]
fn extract_json_handles_plain_fenced_embedded_and_invalid() {
    assert_eq!(
        extract_json(r#"{"a":1}"#).and_then(|v| v.get("a")?.as_i64()),
        Some(1)
    );
    assert_eq!(
        extract_json("```json\n{\"b\":2}\n```").and_then(|v| v.get("b")?.as_i64()),
        Some(2)
    );
    assert_eq!(
        extract_json("Sure, here it is: {\"c\":3} thanks!").and_then(|v| v.get("c")?.as_i64()),
        Some(3)
    );
    assert!(extract_json("[1,2,3]").is_none());
    assert!(extract_json("no braces here").is_none());
}

#[tokio::test]
async fn structured_tool_loop_executes_allowed_rejects_unknown_and_stops_at_round_two() -> TestResult
{
    let round = Arc::new(AtomicUsize::new(0));
    let round_srv = Arc::clone(&round);
    let server = spawn_http_mock(Arc::new(move |req| {
        if req.method != "POST" || !req.path.ends_with("/chat/completions") || !req.headers.contains_key("content-type") {
            return (400, "{}".to_owned());
        }
        let step = round_srv.fetch_add(1, Ordering::SeqCst);
        let parsed: Value = serde_json::from_str(&req.body).unwrap_or(Value::Null);
        match step {
            0 => (
                200,
                json!({
                    "choices": [{
                        "message": {
                            "tool_calls": [
                                { "id": "id-1", "type": "function", "function": { "name": "lookup", "arguments": "{\"q\":\"tea\"}" } },
                                { "id": "id-2", "type": "function", "function": { "name": "forbidden", "arguments": "{}" } }
                            ]
                        }
                    }]
                })
                .to_string(),
            ),
            1 => {
                let msgs = parsed.get("messages").and_then(Value::as_array);
                let has_unknown = msgs.is_some_and(|m| {
                    m.iter().any(|x| {
                        x.get("role").and_then(Value::as_str) == Some("tool")
                            && x.get("content")
                                .and_then(Value::as_str)
                                .is_some_and(|c| c.contains("Unknown tool forbidden"))
                    })
                });
                let reply_json = json!({ "ok": has_unknown });
                (
                    200,
                    json!({ "choices": [{ "message": { "content": reply_json.to_string() } }] })
                        .to_string(),
                )
            }
            _ => (
                200,
                json!({
                    "choices": [{
                        "message": {
                            "tool_calls": [{ "id": "loop", "type": "function", "function": { "name": "lookup", "arguments": "{}" } }]
                        }
                    }]
                })
                .to_string(),
            ),
        }
    }))
    .await?;

    let dir = TempDir::new()?;
    let provider = Arc::new(Provider::new(ProviderConfig {
        file: dir.path().join("provider.json"),
        env: BTreeMap::new(),
        user_home: dir.path().to_path_buf(),
        cwd: dir.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    })?);
    provider.set_settings(ProviderSettings {
        backend: Backend::Custom,
        base_url: format!("http://127.0.0.1:{}/v1", server.addr.port()),
        chat_model: "fixture-model".to_owned(),
        ..ProviderSettings::default()
    });
    let vertex = Vertex::new(provider);
    let tools = vec![json!({ "name": "lookup", "description": "Look up" })];
    let exec = CountingExecutor {
        calls: AtomicUsize::new(0),
    };
    let req = StructuredRequest {
        model: "gemini-3.5-flash-lite",
        instruction: "Return JSON",
        prompt: "Find tea",
        images: &[],
        tools: &tools,
        timeout: Duration::from_secs(10),
    };
    let out = vertex.structured(&req, &exec).await?;
    assert_eq!(out.get("ok").and_then(Value::as_bool), Some(true));
    assert_eq!(exec.calls.load(Ordering::SeqCst), 1);

    let loop_err = vertex.structured(&req, &exec).await;
    assert!(loop_err.is_err_and(|e| e.to_string().contains("kept calling tools")));
    Ok(())
}

#[tokio::test]
async fn vertex_memory_model_runs_memory_learn_against_mock() -> TestResult {
    let server = spawn_http_mock(Arc::new(|_req| {
        let payload = json!({
            "memories": [{
                "kind": "preference",
                "title": "Prefers espresso",
                "text": "The user prefers espresso in the morning."
            }]
        });
        (
            200,
            json!({ "choices": [{ "message": { "content": payload.to_string() } }] }).to_string(),
        )
    }))
    .await?;

    let dir = TempDir::new()?;
    let provider = Arc::new(Provider::new(ProviderConfig {
        file: dir.path().join("provider.json"),
        env: BTreeMap::new(),
        user_home: dir.path().to_path_buf(),
        cwd: dir.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    })?);
    provider.set_settings(ProviderSettings {
        backend: Backend::Custom,
        base_url: format!("http://127.0.0.1:{}/v1", server.addr.port()),
        chat_model: "local-mem".to_owned(),
        ..ProviderSettings::default()
    });
    let model_adapter = VertexMemoryModel::from_provider(provider);
    let memory = Memory::new(dir.path());
    memory
        .learn(
            &model_adapter,
            "I always drink espresso in the morning.",
            "Noted, espresso in the morning.",
            &[],
        )
        .await;
    memory.flush_git();

    let notes = memory.all_notes();
    assert!(
        notes
            .iter()
            .any(|n| n.id.starts_with("inbox/") && n.text.contains("espresso"))
    );
    Ok(())
}
