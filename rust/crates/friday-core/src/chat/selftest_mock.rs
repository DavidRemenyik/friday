use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use serde_json::{Value, json};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::sync::Notify;

pub(super) struct MockState {
    pub(super) turn_count: AtomicUsize,
    pub(super) saw_unavailable_tool: std::sync::Mutex<bool>,
    pub(super) saw_guide_tool: std::sync::Mutex<bool>,
    pub(super) hold_cancel_turn: Notify,
    pub(super) cancel_turn_started: Notify,
}

async fn read_http_body(stream: &mut tokio::net::TcpStream) -> String {
    let mut buf = Vec::new();
    let mut chunk = [0u8; 4096];
    let mut header_end: Option<usize> = None;
    let mut content_len: usize = 0;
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
            let head = String::from_utf8_lossy(buf.get(..pos).unwrap_or_default());
            for line in head.lines() {
                if let Some((k, v)) = line.split_once(':')
                    && k.eq_ignore_ascii_case("content-length")
                {
                    content_len = v.trim().parse::<usize>().unwrap_or(0);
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

fn sse_response(events: &[Value]) -> String {
    let mut body = String::new();
    for ev in events {
        body.push_str("data: ");
        body.push_str(&ev.to_string());
        body.push_str("\n\n");
    }
    body.push_str("data: [DONE]\n\n");
    format!(
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{body}",
        body.len()
    )
}

pub(super) async fn spawn_mock_openai(
    state: Arc<MockState>,
) -> Option<(String, tokio::task::JoinHandle<()>)> {
    let listener = TcpListener::bind("127.0.0.1:0").await.ok()?;
    let addr = listener.local_addr().ok()?;
    let handle = tokio::spawn(async move {
        while let Ok((mut stream, _)) = listener.accept().await {
            let st = Arc::clone(&state);
            tokio::spawn(async move {
                handle_mock_connection(&mut stream, &st).await;
            });
        }
    });
    Some((format!("http://{addr}/v1"), handle))
}

async fn handle_mock_connection(stream: &mut tokio::net::TcpStream, st: &MockState) {
    let raw = read_http_body(stream).await;
    if raw.contains("CANCEL_ME") {
        let head =
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n";
        let first = format!(
            "data: {}\n\n",
            json!({ "choices": [{ "delta": { "content": "starting..." } }] })
        );
        let _w = stream.write_all(head.as_bytes()).await;
        let _w = stream.write_all(first.as_bytes()).await;
        let _f = stream.flush().await;
        st.cancel_turn_started.notify_one();
        st.hold_cancel_turn.notified().await;
        return;
    }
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
    let idx = st.turn_count.fetch_add(1, Ordering::AcqRel);
    let resp = if idx == 0 {
        sse_response(&[json!({
            "choices": [{
                "delta": {
                    "tool_calls": [
                        {
                            "index": 0,
                            "id": "call_1",
                            "type": "function",
                            "function": { "name": "friday_guide", "arguments": "{\"topic\":\"chat\"}" }
                        },
                        {
                            "index": 1,
                            "id": "call_2",
                            "type": "function",
                            "function": { "name": "list_open", "arguments": "{}" }
                        }
                    ]
                },
                "finish_reason": "tool_calls"
            }]
        })])
    } else {
        if raw.contains("not available on this system yet")
            && let Ok(mut g) = st.saw_unavailable_tool.lock()
        {
            *g = true;
        }
        if raw.contains("Double-tap")
            && let Ok(mut g) = st.saw_guide_tool.lock()
        {
            *g = true;
        }
        sse_response(&[
            json!({ "choices": [{ "delta": { "content": "Seven times six is " } }] }),
            json!({ "choices": [{ "delta": { "content": "42." }, "finish_reason": "stop" }] }),
        ])
    };
    let _w = stream.write_all(resp.as_bytes()).await;
}
