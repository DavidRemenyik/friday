use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::windows::named_pipe::ServerOptions;
use tokio::sync::mpsc;
use tokio::task::JoinHandle;

use crate::error::FridayError;

use super::socket::{SocketEvent, drain_lines};

pub(super) fn start_named_pipe(
    path: &Path,
    events: mpsc::UnboundedSender<SocketEvent>,
    writers: Arc<Mutex<HashMap<u64, mpsc::UnboundedSender<Vec<u8>>>>>,
) -> Result<JoinHandle<()>, FridayError> {
    let pipe_name = path.to_string_lossy().into_owned();
    let first = ServerOptions::new()
        .first_pipe_instance(true)
        .reject_remote_clients(true)
        .create(&pipe_name)
        .map_err(|err| {
            FridayError::new(format!("agent bridge: pipe({pipe_name}) failed ({err})"))
        })?;
    let next_id = Arc::new(AtomicU64::new(1));
    let accept_task = tokio::spawn(async move {
        let mut server = first;
        loop {
            if server.connect().await.is_err() {
                break;
            }
            let connected = server;
            server = match ServerOptions::new()
                .reject_remote_clients(true)
                .create(&pipe_name)
            {
                Ok(next) => next,
                Err(_) => break,
            };
            let conn_id = next_id.fetch_add(1, Ordering::Relaxed);
            let (mut reader, mut writer) = tokio::io::split(connected);
            let (tx, mut rx) = mpsc::unbounded_channel::<Vec<u8>>();
            writers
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
            let w_map = Arc::clone(&writers);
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
    Ok(accept_task)
}
