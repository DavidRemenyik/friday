use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, SystemTime};

use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use url::Url;

use crate::account::BrowserOpener;
use crate::account::auth::Clock;

#[derive(Debug)]
pub(super) struct ManualClock {
    now: Mutex<SystemTime>,
}

impl ManualClock {
    pub(super) fn new(at: SystemTime) -> Self {
        Self {
            now: Mutex::new(at),
        }
    }

    pub(super) fn advance(&self, delta: Duration) -> SystemTime {
        let mut guard = self.now.lock().unwrap_or_else(PoisonError::into_inner);
        *guard += delta;
        *guard
    }
}

impl Clock for ManualClock {
    fn now(&self) -> SystemTime {
        *self.now.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

pub(crate) async fn read_http_request(
    stream: &mut tokio::net::TcpStream,
) -> Option<(String, String, BTreeMap<String, String>, Vec<u8>)> {
    let mut buf = Vec::new();
    let mut chunk = [0u8; 4096];
    let mut header_end: Option<usize> = None;
    let mut content_len = 0usize;
    while let Ok(n) = stream.read(&mut chunk).await {
        if n == 0 {
            break;
        }
        buf.extend_from_slice(chunk.get(..n).unwrap_or_default());
        if header_end.is_none()
            && let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n")
        {
            header_end = Some(pos + 4);
            let head = String::from_utf8_lossy(buf.get(..pos).unwrap_or_default());
            for line in head.lines().skip(1) {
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
            break;
        }
    }
    let end = header_end?;
    let head = String::from_utf8_lossy(buf.get(..end.saturating_sub(4)).unwrap_or_default());
    let mut lines = head.lines();
    let first = lines.next()?;
    let mut parts = first.split_whitespace();
    let method = parts.next()?.to_owned();
    let target = parts.next()?.to_owned();
    let mut headers = BTreeMap::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            headers.insert(k.trim().to_ascii_lowercase(), v.trim().to_owned());
        }
    }
    let body = buf
        .get(end..end.saturating_add(content_len).min(buf.len()))
        .unwrap_or_default()
        .to_vec();
    Some((method, target, headers, body))
}

#[derive(Debug)]
pub(super) struct LoopbackOAuthBrowser {
    pub(super) opened: Arc<Mutex<Vec<Url>>>,
}

impl LoopbackOAuthBrowser {
    pub(super) fn new() -> Self {
        Self {
            opened: Arc::new(Mutex::new(Vec::new())),
        }
    }
}

impl BrowserOpener for LoopbackOAuthBrowser {
    fn open_url(&self, url: &Url) -> Result<(), String> {
        self.opened
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(url.clone());
        let redirect = url
            .query_pairs()
            .find(|(k, _)| k == "redirect_uri")
            .map(|(_, v)| v.into_owned());
        let state = url
            .query_pairs()
            .find(|(k, _)| k == "state")
            .map(|(_, v)| v.into_owned());
        if let (Some(redirect), Some(state)) = (redirect, state) {
            tokio::spawn(async move {
                if let Ok(parsed) = Url::parse(&redirect)
                    && let Some(port) = parsed.port()
                    && let Ok(mut stream) =
                        tokio::net::TcpStream::connect(("127.0.0.1", port)).await
                {
                    let req = format!(
                        "GET /?code=test-auth-code&state={state} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"
                    );
                    let _written = stream.write_all(req.as_bytes()).await;
                    let mut resp = Vec::new();
                    let _read = stream.read_to_end(&mut resp).await;
                }
            });
        }
        Ok(())
    }
}
