use std::collections::HashMap;
use std::fs::{self, Permissions};
use std::io::{self, Read as _, Write as _};
use std::os::unix::fs::PermissionsExt as _;
use std::os::unix::net::UnixStream as StdUnixStream;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::Value;
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::UnixListener;
use tokio::sync::mpsc;
use tokio::task::JoinHandle;

use crate::error::FridayError;
use crate::home::FridayHome;

use super::types::MAX_LINE_BYTES;

#[derive(Debug)]
pub enum SocketEvent {
    Message { conn_id: u64, payload: Value },
    Disconnect { conn_id: u64 },
}

pub struct BridgeSocketServer {
    path: PathBuf,
    writers: Arc<Mutex<HashMap<u64, mpsc::UnboundedSender<Vec<u8>>>>>,
    accept_task: JoinHandle<()>,
}

impl std::fmt::Debug for BridgeSocketServer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BridgeSocketServer")
            .field("path", &self.path)
            .finish_non_exhaustive()
    }
}

pub fn default_socket_path(home: &FridayHome) -> PathBuf {
    let preferred = home.join("agent-bridge.sock");
    if preferred.to_string_lossy().len() < 100 {
        return preferred;
    }
    // SAFETY: `geteuid` is an always-safe POSIX query with no pointer arguments.
    let uid = unsafe { libc::geteuid() };
    PathBuf::from(format!("/tmp/friday-bridge-{uid}.sock"))
}

impl BridgeSocketServer {
    pub fn start(
        path: PathBuf,
        events: mpsc::UnboundedSender<SocketEvent>,
    ) -> Result<Self, FridayError> {
        if let Some(parent) = path.parent() {
            let _created = fs::create_dir_all(parent);
        }
        let _removed = fs::remove_file(&path);
        let listener = UnixListener::bind(&path).map_err(|err| {
            FridayError::new(format!(
                "agent bridge: bind({}) failed ({err})",
                path.display()
            ))
        })?;
        fs::set_permissions(&path, Permissions::from_mode(0o600))
            .map_err(|err| FridayError::new(format!("agent bridge: chmod failed ({err})")))?;
        let writers: Arc<Mutex<HashMap<u64, mpsc::UnboundedSender<Vec<u8>>>>> =
            Arc::new(Mutex::new(HashMap::new()));
        let writers_ref = Arc::clone(&writers);
        let next_id = Arc::new(AtomicU64::new(1));
        let accept_task = tokio::spawn(async move {
            while let Ok((stream, _)) = listener.accept().await {
                let conn_id = next_id.fetch_add(1, Ordering::Relaxed);
                let (mut reader, mut writer) = stream.into_split();
                let (tx, mut rx) = mpsc::unbounded_channel::<Vec<u8>>();
                writers_ref
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .insert(conn_id, tx);
                let w_task = tokio::spawn(async move {
                    while let Some(bytes) = rx.recv().await {
                        if writer.write_all(&bytes).await.is_err() {
                            break;
                        }
                    }
                });
                let ev = events.clone();
                let w_map = Arc::clone(&writers_ref);
                tokio::spawn(async move {
                    let mut buf: Vec<u8> = Vec::new();
                    let mut chunk = [0u8; 8192];
                    loop {
                        match reader.read(&mut chunk).await {
                            Ok(0) | Err(_) => break,
                            Ok(n) => {
                                buf.extend_from_slice(chunk.get(..n).unwrap_or_default());
                                drain_lines(conn_id, &mut buf, &ev);
                            }
                        }
                    }
                    w_task.abort();
                    w_map
                        .lock()
                        .unwrap_or_else(PoisonError::into_inner)
                        .remove(&conn_id);
                    let _sent = ev.send(SocketEvent::Disconnect { conn_id });
                });
            }
        });
        Ok(Self {
            path,
            writers,
            accept_task,
        })
    }

    pub fn send(&self, conn_id: u64, payload: &Value) {
        let mut bytes = payload.to_string().into_bytes();
        bytes.push(b'\n');
        let sender = self
            .writers
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .get(&conn_id)
            .cloned();
        if let Some(tx) = sender {
            let _sent = tx.send(bytes);
        }
    }

    pub fn stop(self) {
        self.accept_task.abort();
        self.writers
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clear();
        let _removed = fs::remove_file(&self.path);
    }
}

pub fn drain_lines(conn_id: u64, buf: &mut Vec<u8>, events: &mpsc::UnboundedSender<SocketEvent>) {
    while let Some(nl) = buf.iter().position(|&b| b == b'\n') {
        let line: Vec<u8> = buf.drain(..=nl).collect();
        let slice = line.get(..nl).unwrap_or_default();
        if slice.is_empty() || slice.len() > MAX_LINE_BYTES {
            continue;
        }
        if let Ok(payload) = serde_json::from_slice::<Value>(slice) {
            let _sent = events.send(SocketEvent::Message { conn_id, payload });
        }
    }
    if buf.len() > MAX_LINE_BYTES {
        buf.clear();
    }
}

pub fn relay(path: &Path) -> io::Result<()> {
    let mut hello = Vec::new();
    io::stdin().read_to_end(&mut hello)?;
    let mut stream = StdUnixStream::connect(path)?;
    stream.write_all(&hello)?;
    let mut stdout = io::stdout();
    let mut buf = vec![0u8; 65_536];
    loop {
        let n = stream.read(&mut buf)?;
        if n == 0 {
            break;
        }
        stdout.write_all(buf.get(..n).unwrap_or_default())?;
        stdout.flush()?;
    }
    Ok(())
}
