use std::net::SocketAddr;

use serde_json::{Value, json};
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::TcpListener;
use tokio::sync::oneshot;

pub(super) struct LocalMockServer {
    pub(super) addr: SocketAddr,
    stop: Option<oneshot::Sender<()>>,
}

impl Drop for LocalMockServer {
    fn drop(&mut self) {
        if let Some(tx) = self.stop.take() {
            let _stopped = tx.send(());
        }
    }
}

pub(super) enum MockMode {
    Providers,
    LocalRouting,
}

pub(super) async fn spawn_mock(mode: MockMode) -> Option<LocalMockServer> {
    let listener = TcpListener::bind("127.0.0.1:0").await.ok()?;
    let addr = listener.local_addr().ok()?;
    let (stop_tx, mut stop_rx) = oneshot::channel();
    let is_routing = matches!(mode, MockMode::LocalRouting);
    tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = &mut stop_rx => break,
                accepted = listener.accept() => {
                    let Ok((mut stream, _)) = accepted else { break };
                    tokio::spawn(async move {
                        let req = read_http_request(&mut stream).await;
                        let (status, content_type, body) = if is_routing {
                            handle_local_routing(&req)
                        } else {
                            handle_providers(&req)
                        };
                        let status_text = if status == 200 { "OK" } else { "Bad Request" };
                        let header = format!(
                            "HTTP/1.1 {status} {status_text}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                            body.len()
                        );
                        let _wrote_h = stream.write_all(header.as_bytes()).await;
                        let _wrote_b = stream.write_all(body.as_bytes()).await;
                        let _shut = stream.shutdown().await;
                    });
                }
            }
        }
    });
    Some(LocalMockServer {
        addr,
        stop: Some(stop_tx),
    })
}

struct ParsedRequest {
    path: String,
    auth: Option<String>,
    body: String,
}

async fn read_http_request(stream: &mut tokio::net::TcpStream) -> ParsedRequest {
    let mut raw = Vec::new();
    let mut buf = [0u8; 4096];
    let mut content_len: usize = 0;
    let mut header_end: Option<usize> = None;
    while let Ok(n) = stream.read(&mut buf).await {
        if n == 0 {
            break;
        }
        if let Some(slice) = buf.get(..n) {
            raw.extend_from_slice(slice);
        }
        if header_end.is_none()
            && let Some(pos) = raw.windows(4).position(|w| w == b"\r\n\r\n")
        {
            header_end = Some(pos + 4);
            let head = String::from_utf8_lossy(raw.get(..pos).unwrap_or_default());
            for line in head.lines() {
                if let Some((k, v)) = line.split_once(':')
                    && k.trim().eq_ignore_ascii_case("content-length")
                {
                    content_len = v.trim().parse::<usize>().unwrap_or(0);
                }
            }
        }
        if let Some(end) = header_end
            && raw.len().saturating_sub(end) >= content_len
        {
            break;
        }
    }
    let end = header_end.unwrap_or(raw.len());
    let head = String::from_utf8_lossy(raw.get(..end).unwrap_or_default()).into_owned();
    let body = String::from_utf8_lossy(raw.get(end..).unwrap_or_default()).into_owned();
    let mut lines = head.lines();
    let path = lines
        .next()
        .and_then(|l| l.split_whitespace().nth(1))
        .unwrap_or("")
        .to_owned();
    let mut auth = None;
    for line in lines {
        if let Some((k, v)) = line.split_once(':')
            && k.trim().eq_ignore_ascii_case("authorization")
        {
            auth = Some(v.trim().to_owned());
        }
    }
    ParsedRequest { path, auth, body }
}

fn handle_providers(req: &ParsedRequest) -> (u16, &'static str, String) {
    if req.path.starts_with("/gemini/") {
        if req.path.contains("streamGenerateContent") {
            let chunk = json!({
                "candidates": [{ "content": { "role": "model", "parts": [{ "text": "gemini-stream" }] } }]
            });
            return (200, "text/event-stream", format!("data: {chunk}\n\n"));
        }
        let body = json!({
            "candidates": [{ "content": { "role": "model", "parts": [{ "text": "gemini-ok" }] } }]
        });
        return (200, "application/json", body.to_string());
    }
    if req.path.starts_with("/openai/") {
        let parsed: Value = serde_json::from_str(&req.body).unwrap_or(Value::Null);
        if parsed.get("stream").and_then(Value::as_bool) == Some(true) {
            let c1 = json!({ "choices": [{ "delta": { "content": "openai-stream" } }] });
            let c2 = json!({
                "choices": [{
                    "delta": {
                        "tool_calls": [{
                            "index": 0,
                            "id": "call_oa_1",
                            "function": { "name": "open_app", "arguments": "{\"name\":\"Safari\"}" }
                        }]
                    }
                }]
            });
            return (
                200,
                "text/event-stream",
                format!("data: {c1}\n\ndata: {c2}\n\ndata: [DONE]\n\n"),
            );
        }
        let body = json!({ "choices": [{ "message": { "content": "openai-ok" } }] });
        return (200, "application/json", body.to_string());
    }
    if req.path.starts_with("/anthropic/") {
        let parsed: Value = serde_json::from_str(&req.body).unwrap_or(Value::Null);
        if parsed.get("stream").and_then(Value::as_bool) == Some(true) {
            let e1 = json!({ "type": "content_block_delta", "index": 0, "delta": { "type": "text_delta", "text": "anthropic-stream" } });
            let e2 = json!({ "type": "content_block_start", "index": 1, "content_block": { "type": "tool_use", "id": "tu_1", "name": "open_app" } });
            let e3 = json!({ "type": "content_block_delta", "index": 1, "delta": { "type": "input_json_delta", "partial_json": "{\"name\":\"Safari\"}" } });
            let e4 = json!({ "type": "content_block_stop", "index": 1 });
            return (
                200,
                "text/event-stream",
                format!("data: {e1}\n\ndata: {e2}\n\ndata: {e3}\n\ndata: {e4}\n\n"),
            );
        }
        let body = json!({ "content": [{ "type": "text", "text": "anthropic-ok" }] });
        return (200, "application/json", body.to_string());
    }
    (
        404,
        "application/json",
        json!({ "error": "not found" }).to_string(),
    )
}

fn handle_local_routing(req: &ParsedRequest) -> (u16, &'static str, String) {
    let Ok(body) = serde_json::from_str::<Value>(&req.body) else {
        return (400, "application/json", "{}".to_owned());
    };
    let Some(model) = body.get("model").and_then(Value::as_str) else {
        return (400, "application/json", "{}".to_owned());
    };
    let saved = model == "saved";
    let expected_path = format!("/{model}/chat/completions");
    let expected_auth = if saved {
        Some("Bearer fixture-key")
    } else {
        None
    };
    if req.path != expected_path || req.auth.as_deref() != expected_auth {
        return (400, "application/json", "{}".to_owned());
    }
    let pieces = [
        "<thi",
        "nk>hidden</th",
        "ink>",
        model,
        "<tool_",
        "call>{\"name\":\"remember\",\"arguments\":{\"n\":7}}</tool_call>",
    ];
    if body.get("stream").and_then(Value::as_bool) == Some(true) {
        let mut out = String::new();
        for piece in pieces {
            let chunk = json!({ "choices": [{ "delta": { "content": piece } }] });
            out.push_str("data: ");
            out.push_str(&chunk.to_string());
            out.push_str("\n\n");
        }
        out.push_str("data: [DONE]\n\n");
        (200, "text/event-stream", out)
    } else {
        let full = pieces.concat();
        let reply = json!({ "choices": [{ "message": { "content": full } }] });
        (200, "application/json", reply.to_string())
    }
}
