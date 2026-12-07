use std::collections::BTreeMap;
use std::error::Error;
use std::net::SocketAddr;
use std::sync::Arc;

use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::TcpListener;
use tokio::sync::oneshot;

pub(crate) struct CapturedRequest {
    pub(crate) method: String,
    pub(crate) path: String,
    pub(crate) headers: BTreeMap<String, String>,
    pub(crate) body: String,
}

pub(crate) struct MockHttpServer {
    pub(crate) addr: SocketAddr,
    stop: Option<oneshot::Sender<()>>,
}

impl Drop for MockHttpServer {
    fn drop(&mut self) {
        if let Some(tx) = self.stop.take() {
            let _stopped = tx.send(());
        }
    }
}

pub(crate) type HandlerFn = Arc<dyn Fn(CapturedRequest) -> (u16, String) + Send + Sync>;

pub(crate) async fn spawn_http_mock(handler: HandlerFn) -> Result<MockHttpServer, Box<dyn Error>> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    let (stop_tx, mut stop_rx) = oneshot::channel();
    tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = &mut stop_rx => break,
                accepted = listener.accept() => {
                    let Ok((mut stream, _)) = accepted else { break };
                    let handler = Arc::clone(&handler);
                    tokio::spawn(async move {
                        let mut buf = vec![0u8; 16_384];
                        let Ok(n) = stream.read(&mut buf).await else { return };
                        let req = parse_http(buf.get(..n).unwrap_or_default());
                        let (code, body) = handler(req);
                        let status_text = if code == 200 { "OK" } else { "ERR" };
                        let reply = format!(
                            "HTTP/1.1 {code} {status_text}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                            body.len()
                        );
                        let _wrote = stream.write_all(reply.as_bytes()).await;
                        let _shut = stream.shutdown().await;
                    });
                }
            }
        }
    });
    Ok(MockHttpServer {
        addr,
        stop: Some(stop_tx),
    })
}

fn parse_http(bytes: &[u8]) -> CapturedRequest {
    let text = String::from_utf8_lossy(bytes);
    let (head, body) = text.split_once("\r\n\r\n").unwrap_or((&text, ""));
    let mut lines = head.lines();
    let request_line = lines.next().unwrap_or("");
    let mut parts = request_line.split_whitespace();
    let method = parts.next().unwrap_or("").to_owned();
    let path = parts.next().unwrap_or("").to_owned();
    let mut headers = BTreeMap::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            headers.insert(k.trim().to_ascii_lowercase(), v.trim().to_owned());
        }
    }
    CapturedRequest {
        method,
        path,
        headers,
        body: body.to_owned(),
    }
}
