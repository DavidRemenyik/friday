use std::collections::BTreeMap;
use std::error::Error;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

use friday_core::FridayHome;
use friday_core::Settings;
use friday_core::account::SecretString;
use friday_core::chat::{ChatRole, ChatService, ChatStore, describe_tool, finish_tool_result};
use friday_core::memory::Memory;
use friday_core::model::Vertex;
use friday_core::provider::{Backend, Provider, ProviderConfig, ProviderSettings};
use serde_json::{Value, json};
use tempfile::TempDir;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::sync::Notify;

type TestResult = Result<(), Box<dyn Error>>;

fn temp_home() -> Result<(TempDir, FridayHome, Arc<Settings>), Box<dyn Error>> {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    Ok((dir, home, settings))
}

fn custom_provider(home: &FridayHome, base_url: String) -> Result<Arc<Provider>, Box<dyn Error>> {
    let provider = Provider::new(ProviderConfig {
        file: home.join("provider.json"),
        env: BTreeMap::new(),
        user_home: home.path().to_path_buf(),
        cwd: home.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    })?;
    provider.set_settings(ProviderSettings {
        backend: Backend::Custom,
        base_url,
        text_key: SecretString::new("k"),
        chat_model: "mock-chat".to_owned(),
        fast_model: "mock-fast".to_owned(),
        ..ProviderSettings::default()
    });
    Ok(Arc::new(provider))
}

async fn read_body(stream: &mut tokio::net::TcpStream) -> String {
    let mut buf = Vec::new();
    let mut chunk = [0u8; 4096];
    let mut header_end: Option<usize> = None;
    let mut content_len = 0usize;
    while let Ok(n) = stream.read(&mut chunk).await {
        if n == 0 {
            break;
        }
        if let Some(slice) = chunk.get(..n) {
            buf.extend_from_slice(slice);
        }
        if header_end.is_none()
            && let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n")
        {
            header_end = Some(pos + 4);
            for line in String::from_utf8_lossy(buf.get(..pos).unwrap_or_default()).lines() {
                if let Some((k, v)) = line.split_once(':')
                    && k.eq_ignore_ascii_case("content-length")
                {
                    content_len = v.trim().parse().unwrap_or(0);
                }
            }
        }
        if let Some(end) = header_end
            && buf.len() >= end.saturating_add(content_len)
        {
            return String::from_utf8_lossy(buf.get(end..).unwrap_or_default()).into_owned();
        }
    }
    String::new()
}

fn sse_reply(chunks: &[Value]) -> String {
    let mut body = String::new();
    for c in chunks {
        body.push_str("data: ");
        body.push_str(&c.to_string());
        body.push_str("\n\n");
    }
    body.push_str("data: [DONE]\n\n");
    format!(
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{body}",
        body.len()
    )
}

async fn spawn_tool_mock(
    saw_unavailable: Arc<AtomicBool>,
    saw_remembered: Arc<AtomicBool>,
) -> Result<(String, tokio::task::JoinHandle<()>), Box<dyn Error>> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    let calls = Arc::new(AtomicUsize::new(0));
    let server = tokio::spawn(async move {
        while let Ok((mut stream, _)) = listener.accept().await {
            let calls = Arc::clone(&calls);
            let saw_u = Arc::clone(&saw_unavailable);
            let saw_r = Arc::clone(&saw_remembered);
            tokio::spawn(async move {
                let raw = read_body(&mut stream).await;
                if !raw.contains("\"stream\":true") && !raw.contains("\"stream\": true") {
                    let body = json!({
                        "choices": [{ "message": { "role": "assistant", "content": "{\"memories\":[]}" } }]
                    })
                    .to_string();
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{body}",
                        body.len()
                    );
                    let _w = stream.write_all(resp.as_bytes()).await;
                    return;
                }
                let n = calls.fetch_add(1, Ordering::AcqRel);
                let resp = if n == 0 {
                    sse_reply(&[json!({
                        "choices": [{
                            "delta": {
                                "tool_calls": [
                                    {
                                        "index": 0, "id": "tc1", "type": "function",
                                        "function": { "name": "remember", "arguments": "{\"text\":\"Uses Zed editor\",\"kind\":\"preference\"}" }
                                    },
                                    {
                                        "index": 1, "id": "tc2", "type": "function",
                                        "function": { "name": "open_app", "arguments": "{\"name\":\"Safari\"}" }
                                    }
                                ]
                            },
                            "finish_reason": "tool_calls"
                        }]
                    })])
                } else {
                    if raw.contains("not available on this system yet") {
                        saw_u.store(true, Ordering::Release);
                    }
                    if let Ok(req_json) = serde_json::from_str::<Value>(&raw)
                        && req_json
                            .get("messages")
                            .and_then(Value::as_array)
                            .is_some_and(|msgs| {
                                msgs.iter().any(|m| {
                                    m.get("role").and_then(Value::as_str) == Some("tool")
                                        && m.get("content")
                                            .and_then(Value::as_str)
                                            .is_some_and(|c| c.contains("\"stored\":true"))
                                })
                            })
                    {
                        saw_r.store(true, Ordering::Release);
                    }
                    sse_reply(&[
                        json!({ "choices": [{ "delta": { "content": "Saved and " } }] }),
                        json!({ "choices": [{ "delta": { "content": "noted." }, "finish_reason": "stop" }] }),
                    ])
                };
                let _w = stream.write_all(resp.as_bytes()).await;
            });
        }
    });
    Ok((format!("http://{addr}/v1"), server))
}

#[tokio::test]
async fn chat_service_streams_runs_tools_handles_unavailable_and_persists_history() -> TestResult {
    let (_dir, home, settings) = temp_home()?;
    let saw_unavailable = Arc::new(AtomicBool::new(false));
    let saw_remembered = Arc::new(AtomicBool::new(false));
    let (base_url, server) =
        spawn_tool_mock(Arc::clone(&saw_unavailable), Arc::clone(&saw_remembered)).await?;
    let provider = custom_provider(&home, base_url)?;
    let memory = Arc::new(Memory::new(home.path()));
    let service = ChatService::new(
        home.clone(),
        settings,
        Vertex::new(provider),
        Arc::clone(&memory),
        None,
    );

    let snap = service
        .send_and_wait("Remember I use Zed and open Safari.", true)
        .await;
    assert_eq!(snap.failure, None);
    let reply = snap
        .chat
        .messages
        .iter()
        .find(|m| m.role == ChatRole::Friday)
        .ok_or("missing friday reply")?;
    assert_eq!(reply.text, "Saved and noted.");
    assert!(saw_unavailable.load(Ordering::Acquire));
    assert!(saw_remembered.load(Ordering::Acquire));
    assert_eq!(memory.search("Zed", 5).len(), 1);

    let reloaded = ChatStore::open(home.join("chats"));
    let stored_chat = reloaded.get(&snap.chat.id).ok_or("persisted chat")?;
    assert_eq!(stored_chat.messages.len(), 2);

    let transcript = service.new_chat().ok_or("consolidation transcript")?;
    assert!(transcript.contains("Saved and noted."));
    assert_eq!(service.snapshot().chat.messages.len(), 0);
    server.abort();
    Ok(())
}

#[tokio::test]
async fn chat_service_cancels_in_flight_stream() -> TestResult {
    let (_dir, home, settings) = temp_home()?;
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    let started = Arc::new(Notify::new());
    let release = Arc::new(Notify::new());
    let s_clone = Arc::clone(&started);
    let r_clone = Arc::clone(&release);

    let server = tokio::spawn(async move {
        if let Ok((mut stream, _)) = listener.accept().await {
            let _body = read_body(&mut stream).await;
            let head =
                "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n";
            let chunk = format!(
                "data: {}\n\n",
                json!({ "choices": [{ "delta": { "content": "partial" } }] })
            );
            let _w = stream.write_all(head.as_bytes()).await;
            let _w = stream.write_all(chunk.as_bytes()).await;
            let _f = stream.flush().await;
            s_clone.notify_one();
            r_clone.notified().await;
        }
    });

    let provider = custom_provider(&home, format!("http://{addr}/v1"))?;
    let service = Arc::new(ChatService::new(
        home.clone(),
        settings,
        Vertex::new(provider),
        Arc::new(Memory::new(home.path())),
        None,
    ));

    let svc = Arc::clone(&service);
    let task = tokio::spawn(async move { svc.send_and_wait("Hold on", false).await });
    started.notified().await;
    service.cancel();
    release.notify_one();
    let snap = task.await?;
    assert!(!snap.replying);
    assert_eq!(snap.failure, None);
    server.abort();
    Ok(())
}

#[test]
fn tool_labels_and_result_truncation_match_swift_contract() {
    assert_eq!(
        describe_tool("read_file", &json!({ "path": "/tmp/hello.rs" })),
        "Reading hello.rs"
    );
    assert_eq!(describe_tool("recall", &json!({})), "Checking memory");
    let big = "x".repeat(25_000);
    let finished = finish_tool_result(json!({ "text": big }));
    assert_eq!(finished.get("status").and_then(Value::as_str), Some("ok"));
    assert!(
        finished
            .get("result_start")
            .and_then(Value::as_str)
            .is_some()
    );
    assert!(
        finished
            .get("message")
            .and_then(Value::as_str)
            .is_some_and(|m| m.contains("Cut to the first 20000"))
    );
    let err = finish_tool_result(json!({ "error": "boom" }));
    assert_eq!(err.get("status").and_then(Value::as_str), Some("error"));
    assert_eq!(err.get("message").and_then(Value::as_str), Some("boom"));
}
