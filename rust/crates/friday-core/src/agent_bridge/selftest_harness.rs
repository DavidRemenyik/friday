use std::io::{BufRead as _, BufReader, Write as _};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::Value;
use tokio::sync::{Notify, watch};

use super::types::{
    BridgeFuture, FinishSummarizer, IdleProvider, IslandPromptItem, PhoneDispatcher,
};

#[derive(Debug, Default)]
pub(super) struct TestIdle(pub(super) AtomicBool);

impl IdleProvider for TestIdle {
    fn is_user_away(&self) -> bool {
        self.0.load(Ordering::Acquire)
    }
}

#[derive(Debug, Default)]
pub(super) struct TestPhone {
    pub(super) pushed: Mutex<Vec<String>>,
    pub(super) notify: Notify,
}

impl PhoneDispatcher for TestPhone {
    fn publish(&self, item: IslandPromptItem) -> BridgeFuture<'_, ()> {
        Box::pin(async move {
            self.pushed
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .push(item.id);
            self.notify.notify_waiters();
        })
    }

    fn clear(&self, _id: String) -> BridgeFuture<'_, ()> {
        Box::pin(async {})
    }
}

#[derive(Debug, Default)]
pub(super) struct TestSummarizer {
    pub(super) captured: Mutex<Option<(String, String, String)>>,
    pub(super) notify: Notify,
}

impl FinishSummarizer for TestSummarizer {
    fn summarize(
        &self,
        _agent: String,
        _title: String,
        session_prompt: String,
        last_user: String,
        assistant: String,
    ) -> BridgeFuture<'_, Option<String>> {
        Box::pin(async move {
            *self.captured.lock().unwrap_or_else(PoisonError::into_inner) =
                Some((session_prompt, last_user, assistant.clone()));
            self.notify.notify_waiters();
            Some(format!("Summary: {assistant}"))
        })
    }
}

#[cfg(unix)]
pub(super) struct SyncClient {
    reader: BufReader<std::os::unix::net::UnixStream>,
    writer: std::os::unix::net::UnixStream,
}

#[cfg(windows)]
pub(super) struct SyncClient {
    reader: BufReader<uds_windows::UnixStream>,
    writer: uds_windows::UnixStream,
}

impl SyncClient {
    pub(super) fn connect(path: &Path) -> Option<Self> {
        #[cfg(unix)]
        let stream = std::os::unix::net::UnixStream::connect(path).ok()?;
        #[cfg(windows)]
        let stream = uds_windows::UnixStream::connect(path).ok()?;
        let _to = stream.set_read_timeout(Some(Duration::from_secs(3)));
        let writer = stream.try_clone().ok()?;
        Some(Self {
            reader: BufReader::new(stream),
            writer,
        })
    }

    pub(super) fn send(&mut self, obj: &Value) -> bool {
        let mut line = obj.to_string();
        line.push('\n');
        self.writer.write_all(line.as_bytes()).is_ok() && self.writer.flush().is_ok()
    }

    pub(super) fn read_line(&mut self) -> Option<Value> {
        let mut line = String::new();
        let n = self.reader.read_line(&mut line).ok()?;
        if n == 0 {
            return None;
        }
        serde_json::from_str(line.trim()).ok()
    }
}

pub(super) async fn wait_prompts<F>(
    rx: &mut watch::Receiver<Vec<IslandPromptItem>>,
    pred: F,
) -> bool
where
    F: Fn(&[IslandPromptItem]) -> bool,
{
    let work = async {
        loop {
            if pred(&rx.borrow()) {
                return true;
            }
            if rx.changed().await.is_err() {
                return false;
            }
        }
    };
    tokio::time::timeout(Duration::from_secs(3), work)
        .await
        .unwrap_or(false)
}

pub(super) async fn read_line_async(client: Arc<Mutex<SyncClient>>) -> Option<Value> {
    tokio::task::spawn_blocking(move || {
        let mut guard = client.lock().unwrap_or_else(PoisonError::into_inner);
        guard.read_line()
    })
    .await
    .ok()
    .flatten()
}

pub(super) fn send_sync(client: &Arc<Mutex<SyncClient>>, obj: &Value) -> bool {
    let mut guard = client.lock().unwrap_or_else(PoisonError::into_inner);
    guard.send(obj)
}
