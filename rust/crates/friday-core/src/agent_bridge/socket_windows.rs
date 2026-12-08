use std::collections::HashMap;
use std::fs;
use std::io::{self, Read as _, Write as _};
use std::net::Shutdown;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::thread;

use serde_json::Value;
use tokio::sync::mpsc;
use tokio::task::JoinHandle;
use uds_windows::{UnixListener, UnixStream};

use crate::account::permissions;
use crate::error::FridayError;
use crate::home::FridayHome;

use super::socket_windows_pipe::start_named_pipe;
use super::types::MAX_LINE_BYTES;

#[derive(Debug)]
pub enum SocketEvent {
    Message { conn_id: u64, payload: Value },
    Disconnect { conn_id: u64 },
}

enum Backend {
    Unix {
        path: PathBuf,
        stopped: Arc<AtomicBool>,
        streams: Arc<Mutex<HashMap<u64, UnixStream>>>,
        accept_thread: Option<thread::JoinHandle<()>>,
    },
    NamedPipe {
        accept_task: JoinHandle<()>,
    },
}

pub struct BridgeSocketServer {
    writers: Arc<Mutex<HashMap<u64, mpsc::UnboundedSender<Vec<u8>>>>>,
    backend: Backend,
}

impl std::fmt::Debug for BridgeSocketServer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BridgeSocketServer").finish_non_exhaustive()
    }
}

pub fn default_socket_path(home: &FridayHome) -> PathBuf {
    home.join("agent-bridge.sock")
}

pub fn is_named_pipe(path: &Path) -> bool {
    path.to_string_lossy().starts_with(r"\\.\pipe\")
}

impl BridgeSocketServer {
    pub fn start(
        path: PathBuf,
        events: mpsc::UnboundedSender<SocketEvent>,
    ) -> Result<Self, FridayError> {
        let writers: Arc<Mutex<HashMap<u64, mpsc::UnboundedSender<Vec<u8>>>>> =
            Arc::new(Mutex::new(HashMap::new()));
        if is_named_pipe(&path) {
            let accept_task = start_named_pipe(&path, events, Arc::clone(&writers))?;
            return Ok(Self {
                writers,
                backend: Backend::NamedPipe { accept_task },
            });
        }
        Self::start_af_unix(path, events, writers)
    }

    fn start_af_unix(
        path: PathBuf,
        events: mpsc::UnboundedSender<SocketEvent>,
        writers: Arc<Mutex<HashMap<u64, mpsc::UnboundedSender<Vec<u8>>>>>,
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
        permissions::ensure_owner_only(&path)
            .map_err(|err| FridayError::new(format!("agent bridge: acl failed ({err})")))?;
        let streams: Arc<Mutex<HashMap<u64, UnixStream>>> = Arc::new(Mutex::new(HashMap::new()));
        let stopped = Arc::new(AtomicBool::new(false));
        let next_id = Arc::new(AtomicU64::new(1));

        let w_ref = Arc::clone(&writers);
        let s_ref = Arc::clone(&streams);
        let stop_ref = Arc::clone(&stopped);
        let accept_thread = thread::spawn(move || {
            while !stop_ref.load(Ordering::Acquire) {
                let Ok((stream, _)) = listener.accept() else {
                    break;
                };
                if stop_ref.load(Ordering::Acquire) {
                    let _shut = stream.shutdown(Shutdown::Both);
                    break;
                }
                let (Ok(mut writer_stream), Ok(shutdown_stream)) =
                    (stream.try_clone(), stream.try_clone())
                else {
                    continue;
                };
                let conn_id = next_id.fetch_add(1, Ordering::Relaxed);
                let (tx, mut rx) = mpsc::unbounded_channel::<Vec<u8>>();
                w_ref
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .insert(conn_id, tx);
                s_ref
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .insert(conn_id, shutdown_stream);
                thread::spawn(move || {
                    while let Some(bytes) = rx.blocking_recv() {
                        if writer_stream.write_all(&bytes).is_err() {
                            break;
                        }
                    }
                });
                let ev = events.clone();
                let w_map = Arc::clone(&w_ref);
                let s_map = Arc::clone(&s_ref);
                thread::spawn(move || {
                    let mut reader = stream;
                    let mut buf: Vec<u8> = Vec::new();
                    let mut chunk = [0u8; 8192];
                    loop {
                        match reader.read(&mut chunk) {
                            Ok(0) | Err(_) => break,
                            Ok(n) => {
                                buf.extend_from_slice(chunk.get(..n).unwrap_or_default());
                                drain_lines(conn_id, &mut buf, &ev);
                            }
                        }
                    }
                    w_map
                        .lock()
                        .unwrap_or_else(PoisonError::into_inner)
                        .remove(&conn_id);
                    s_map
                        .lock()
                        .unwrap_or_else(PoisonError::into_inner)
                        .remove(&conn_id);
                    let _sent = ev.send(SocketEvent::Disconnect { conn_id });
                });
            }
        });
        Ok(Self {
            writers,
            backend: Backend::Unix {
                path,
                stopped,
                streams,
                accept_thread: Some(accept_thread),
            },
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
        self.writers
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clear();
        match self.backend {
            Backend::Unix {
                path,
                stopped,
                streams,
                accept_thread,
            } => {
                stopped.store(true, Ordering::Release);
                let _wake = UnixStream::connect(&path);
                let live: Vec<UnixStream> = streams
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .drain()
                    .map(|(_, s)| s)
                    .collect();
                for s in live {
                    let _shut = s.shutdown(Shutdown::Both);
                }
                if let Some(handle) = accept_thread {
                    let _joined = handle.join();
                }
                let _removed = fs::remove_file(&path);
            }
            Backend::NamedPipe { accept_task } => {
                accept_task.abort();
            }
        }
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
    let mut stream = UnixStream::connect(path)?;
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
