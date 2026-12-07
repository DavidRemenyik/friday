use std::collections::HashMap;
use std::sync::Arc;

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::sync::oneshot;
use url::Url;

use crate::error::UpdaterError;

#[derive(Clone)]
pub(crate) struct MockRoute {
    pub(crate) status: u16,
    pub(crate) body: Vec<u8>,
    pub(crate) omit_content_length: bool,
}

impl MockRoute {
    pub(crate) fn ok(body: Vec<u8>) -> Self {
        Self {
            status: 200,
            body,
            omit_content_length: false,
        }
    }

    pub(crate) fn chunked_ok(body: Vec<u8>) -> Self {
        Self {
            status: 200,
            body,
            omit_content_length: true,
        }
    }
}

pub(crate) struct MockServer {
    pub(crate) base_url: Url,
    shutdown: Option<oneshot::Sender<()>>,
}

impl Drop for MockServer {
    fn drop(&mut self) {
        if let Some(tx) = self.shutdown.take() {
            let _stopped = tx.send(());
        }
    }
}

impl MockServer {
    pub(crate) async fn start_with<F>(build_routes: F) -> Result<Self, UpdaterError>
    where
        F: FnOnce(&Url) -> Result<HashMap<String, MockRoute>, UpdaterError>,
    {
        let listener =
            TcpListener::bind("127.0.0.1:0")
                .await
                .map_err(|source| UpdaterError::Io {
                    path: std::path::PathBuf::from("127.0.0.1:0"),
                    source,
                })?;
        let addr = listener.local_addr().map_err(|source| UpdaterError::Io {
            path: std::path::PathBuf::from("127.0.0.1:0"),
            source,
        })?;
        let base_url = Url::parse(&format!("http://127.0.0.1:{}", addr.port()))
            .map_err(|_| UpdaterError::InvalidUrl(addr.to_string()))?;

        let routes = Arc::new(build_routes(&base_url)?);
        let (shutdown_tx, mut shutdown_rx) = oneshot::channel();
        tokio::spawn(async move {
            loop {
                tokio::select! {
                    _ = &mut shutdown_rx => break,
                    accepted = listener.accept() => {
                        let Ok((mut socket, _)) = accepted else {
                            break;
                        };
                        let routes = Arc::clone(&routes);
                        tokio::spawn(async move {
                            serve_connection(&mut socket, &routes).await;
                        });
                    }
                }
            }
        });

        Ok(Self {
            base_url,
            shutdown: Some(shutdown_tx),
        })
    }
}

async fn serve_connection(socket: &mut tokio::net::TcpStream, routes: &HashMap<String, MockRoute>) {
    let mut buf = [0_u8; 4096];
    let Ok(n) = socket.read(&mut buf).await else {
        return;
    };
    let req = String::from_utf8_lossy(buf.get(..n).unwrap_or(&[]));
    let path = req
        .lines()
        .next()
        .and_then(|line| line.split_whitespace().nth(1))
        .unwrap_or("/");
    let response = routes.get(path).cloned().unwrap_or(MockRoute {
        status: 404,
        body: b"not found".to_vec(),
        omit_content_length: false,
    });
    let reason = if response.status == 200 {
        "OK"
    } else {
        "Not Found"
    };
    let header = if response.omit_content_length {
        format!(
            "HTTP/1.1 {} {reason}\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n",
            response.status
        )
    } else {
        format!(
            "HTTP/1.1 {} {reason}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            response.status,
            response.body.len()
        )
    };
    if socket.write_all(header.as_bytes()).await.is_err() {
        return;
    }
    if response.omit_content_length {
        for chunk in response.body.chunks(1024) {
            let prefix = format!("{:x}\r\n", chunk.len());
            if socket.write_all(prefix.as_bytes()).await.is_err()
                || socket.write_all(chunk).await.is_err()
                || socket.write_all(b"\r\n").await.is_err()
            {
                return;
            }
        }
        let _end = socket.write_all(b"0\r\n\r\n").await;
    } else {
        let _body = socket.write_all(&response.body).await;
    }
    let _closed = socket.shutdown().await;
}
