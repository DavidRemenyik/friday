use std::fmt;

use serde_json::Value;
use tokio::sync::mpsc;
use tokio::task::JoinHandle;

use super::error::ProviderError;

pub struct EventStream {
    rx: mpsc::Receiver<Result<Value, ProviderError>>,
    task: Option<JoinHandle<()>>,
}

impl fmt::Debug for EventStream {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("EventStream").finish_non_exhaustive()
    }
}

impl Drop for EventStream {
    fn drop(&mut self) {
        if let Some(task) = self.task.take() {
            task.abort();
        }
    }
}

impl EventStream {
    pub fn spawn<F, Fut>(worker: F) -> Self
    where
        F: FnOnce(mpsc::Sender<Result<Value, ProviderError>>) -> Fut + Send + 'static,
        Fut: std::future::Future<Output = ()> + Send + 'static,
    {
        let (tx, rx) = mpsc::channel(32);
        let task = tokio::spawn(worker(tx));
        Self {
            rx,
            task: Some(task),
        }
    }

    pub fn failing(err: ProviderError) -> Self {
        let (tx, rx) = mpsc::channel(1);
        let _sent = tx.try_send(Err(err));
        Self { rx, task: None }
    }

    pub async fn next(&mut self) -> Option<Result<Value, ProviderError>> {
        self.rx.recv().await
    }

    pub fn cancel(&mut self) {
        if let Some(task) = self.task.take() {
            task.abort();
        }
        self.rx.close();
    }
}

pub fn check_http(status: u16, body: &[u8], service: &str) -> Result<(), ProviderError> {
    if (200..300).contains(&status) {
        return Ok(());
    }
    let parsed = serde_json::from_slice::<Value>(body).ok();
    let message = parsed
        .as_ref()
        .and_then(|v| {
            v.get("error")
                .and_then(|e| {
                    e.get("message")
                        .and_then(Value::as_str)
                        .or_else(|| e.as_str())
                })
                .or_else(|| v.get("message").and_then(Value::as_str))
        })
        .map_or_else(
            || format!("{service} request failed ({status})"),
            str::to_owned,
        );
    Err(ProviderError::with_status(message, status))
}

pub async fn check_stream_http(
    response: reqwest::Response,
    service: &str,
) -> Result<reqwest::Response, ProviderError> {
    let status = response.status().as_u16();
    if status == 200 {
        return Ok(response);
    }
    let bytes = response
        .bytes()
        .await
        .map(|b| b.to_vec())
        .unwrap_or_default();
    check_http(status, &bytes, service)?;
    Err(ProviderError::with_status(
        format!("{service} request failed ({status})"),
        status,
    ))
}

#[derive(Debug)]
pub struct SseLines {
    response: reqwest::Response,
    buffer: Vec<u8>,
    eof: bool,
    service: String,
}

impl SseLines {
    pub fn new(response: reqwest::Response, service: impl Into<String>) -> Self {
        Self {
            response,
            buffer: Vec::new(),
            eof: false,
            service: service.into(),
        }
    }

    pub async fn next_line(&mut self) -> Result<Option<String>, ProviderError> {
        loop {
            if let Some(pos) = self.buffer.iter().position(|&b| b == b'\n') {
                let mut line: Vec<u8> = self.buffer.drain(..=pos).collect();
                if line.last() == Some(&b'\n') {
                    line.pop();
                }
                if line.last() == Some(&b'\r') {
                    line.pop();
                }
                return Ok(Some(String::from_utf8_lossy(&line).into_owned()));
            }
            if self.eof {
                if self.buffer.is_empty() {
                    return Ok(None);
                }
                let mut line = std::mem::take(&mut self.buffer);
                if line.last() == Some(&b'\r') {
                    line.pop();
                }
                return Ok(Some(String::from_utf8_lossy(&line).into_owned()));
            }
            match self.response.chunk().await {
                Ok(Some(chunk)) => self.buffer.extend_from_slice(&chunk),
                Ok(None) => self.eof = true,
                Err(err) => {
                    return Err(ProviderError::new(format!(
                        "{} stream failed: {err}",
                        self.service
                    )));
                }
            }
        }
    }
}
