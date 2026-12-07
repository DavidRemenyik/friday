use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::Duration;

use base64::{Engine as _, engine::general_purpose::STANDARD};
use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use thiserror::Error;
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::broadcast;
use tokio::time::timeout;
use tokio_tungstenite::tungstenite::handshake::server::{ErrorResponse, Request, Response};
use tokio_tungstenite::tungstenite::{Error as WsError, Message};
use tokio_tungstenite::{WebSocketStream, accept_hdr_async};

use crate::account::{Account, AccountConfig, SealedTransport, SystemClock, TokenExchanger};
use crate::memory::{Memory, current_platform};
use crate::settings::Settings;
use crate::{AccountError, CoreError, FridayHome};

use super::handle::AgentHandle;
use super::ports::{LiveSessionFactory, TalkOverTranscriber};
use super::types::{AgentConfig, AgentNotice};

pub(super) const BOUND: Duration = Duration::from_secs(8);
const IDENTITY: &str = "test:agent:agent@example.invalid";

pub(super) type MockSocket = WebSocketStream<TcpStream>;

#[derive(Debug, Error)]
pub(super) enum MockError {
    #[error("mock I/O failed: {0}")]
    Io(#[from] std::io::Error),
    #[error("settings error: {0}")]
    Settings(#[from] CoreError),
    #[error("account error: {0}")]
    Account(#[from] AccountError),
    #[error("WebSocket error: {0}")]
    Socket(#[from] Box<WsError>),
    #[error("invalid JSON: {0}")]
    Json(#[from] serde_json::Error),
    #[error("selftest check failed: {0}")]
    Check(&'static str),
}

pub(super) fn check(cond: bool, label: &'static str) -> Result<(), MockError> {
    if cond {
        Ok(())
    } else {
        Err(MockError::Check(label))
    }
}

pub(super) fn mock_account(
    home: &FridayHome,
    listener: &TcpListener,
) -> Result<(Arc<Settings>, Arc<Account>), MockError> {
    let url = format!("http://{}", listener.local_addr()?);
    let settings = Arc::new(Settings::load(
        home,
        BTreeMap::from([
            ("contextURL".to_owned(), url.clone()),
            ("contextTestIdentity".to_owned(), IDENTITY.to_owned()),
        ]),
    )?);
    settings.set_custom_gateway_url(&url)?;
    let config = AccountConfig {
        file: home.join("account.json"),
        test_overrides: true,
        sealed: SealedTransport::with_services(Vec::new(), None)?,
        token_exchanger: TokenExchanger::default_firebase()?,
        clock: Arc::new(SystemClock),
        on_change: None,
    };
    Ok((
        Arc::clone(&settings),
        Arc::new(Account::with_config(settings, config)),
    ))
}

pub(super) fn spawn_live_agent(
    home: &FridayHome,
    listener: &TcpListener,
    idle_timeout: Option<Duration>,
    transcriber: Option<Arc<dyn TalkOverTranscriber>>,
) -> Result<(AgentHandle, broadcast::Receiver<AgentNotice>), MockError> {
    let (settings, account) = mock_account(home, listener)?;
    let memory = Arc::new(Memory::new(home.path()));
    let factory = Arc::new(LiveSessionFactory::new(account, None));
    let mut deps = super::AgentDeps::headless(settings, memory, factory);
    if let Some(stt) = transcriber {
        deps.transcriber = stt;
    }
    let mut config = AgentConfig::headless(current_platform());
    config.idle_timeout = idle_timeout;
    let handle = AgentHandle::spawn(config, deps);
    let notices = handle.subscribe_notices();
    Ok((handle, notices))
}

pub(super) async fn accept(listener: &TcpListener) -> Result<MockSocket, MockError> {
    let (stream, _) = listener.accept().await?;
    accept_hdr_async(stream, |request: &Request, response: Response| {
        let valid_path = request
            .uri()
            .path_and_query()
            .is_some_and(|path| path.as_str() == "/v1/live");
        let valid_auth = request
            .headers()
            .get("authorization")
            .and_then(|auth| auth.to_str().ok())
            == Some("Bearer test:agent:agent@example.invalid");
        if valid_path && valid_auth {
            Ok(response)
        } else {
            let mut denied = ErrorResponse::new(Some("unexpected upgrade".to_owned()));
            *denied.status_mut() = tokio_tungstenite::tungstenite::http::StatusCode::FORBIDDEN;
            Err(denied)
        }
    })
    .await
    .map_err(Box::new)
    .map_err(Into::into)
}

pub(super) async fn accept_and_setup(
    listener: &TcpListener,
    expect_holds_turns: Option<bool>,
) -> Result<MockSocket, MockError> {
    let mut socket = accept(listener).await?;
    let setup = recv_json(&mut socket, "setup frame").await?;
    check(setup.get("setup").is_some(), "setup key present")?;
    if let Some(expected) = expect_holds_turns {
        let has_vad = setup
            .pointer("/setup/realtimeInputConfig/automaticActivityDetection/silenceDurationMs")
            == Some(&json!(30_000));
        check(has_vad == expected, "holds_turns setup flag")?;
    }
    send_json(&mut socket, &json!({ "setupComplete": {} })).await?;
    Ok(socket)
}

pub(super) async fn recv_json(
    socket: &mut MockSocket,
    label: &'static str,
) -> Result<Value, MockError> {
    while let Some(frame) = socket.next().await {
        match frame.map_err(Box::new)? {
            Message::Text(text) => return Ok(serde_json::from_str(text.as_str())?),
            Message::Binary(bytes) => return Ok(serde_json::from_slice(&bytes)?),
            Message::Ping(_) | Message::Pong(_) | Message::Frame(_) => {}
            Message::Close(_) => return Err(MockError::Check(label)),
        }
    }
    Err(MockError::Check(label))
}

pub(super) async fn send_json(socket: &mut MockSocket, value: &Value) -> Result<(), MockError> {
    socket
        .send(Message::Text(value.to_string().into()))
        .await
        .map_err(Box::new)
        .map_err(Into::into)
}

pub(super) async fn expect_close(socket: &mut MockSocket) -> Result<(), MockError> {
    while let Some(frame) = socket.next().await {
        if matches!(frame.map_err(Box::new)?, Message::Close(_)) {
            let _flushed = socket.flush().await;
            return Ok(());
        }
    }
    Ok(())
}

pub(super) fn audio_reply(user: &str, assistant: &str) -> Value {
    let pcm_b64 = STANDARD.encode([0u8, 12, 0, 24, 0, 12, 0, 0]);
    json!({
        "serverContent": {
            "inputTranscription": { "text": user },
            "outputTranscription": { "text": assistant },
            "modelTurn": {
                "parts": [{
                    "inlineData": {
                        "mimeType": "audio/pcm;rate=24000",
                        "data": pcm_b64
                    }
                }]
            },
            "turnComplete": true
        }
    })
}

pub(super) fn loud_pcm(bytes: usize) -> Vec<u8> {
    let samples = bytes / 2;
    let mut out = Vec::with_capacity(samples * 2);
    for idx in 0..samples {
        let sample: i16 = if (idx / 8) % 2 == 0 { 8_000 } else { -8_000 };
        out.extend_from_slice(&sample.to_le_bytes());
    }
    out
}

pub(super) async fn wait_notice<F>(
    notices: &mut broadcast::Receiver<AgentNotice>,
    label: &'static str,
    mut predicate: F,
) -> Result<AgentNotice, MockError>
where
    F: FnMut(&AgentNotice) -> bool,
{
    timeout(BOUND, async {
        loop {
            match notices.recv().await {
                Ok(notice) => {
                    if matches!(notice, AgentNotice::Failed(_)) && !predicate(&notice) {
                        return Err(MockError::Check(label));
                    }
                    if predicate(&notice) {
                        return Ok(notice);
                    }
                }
                Err(_) => return Err(MockError::Check(label)),
            }
        }
    })
    .await
    .map_err(|_| MockError::Check(label))?
}

pub(super) async fn wait_notice_unbounded<F>(
    notices: &mut broadcast::Receiver<AgentNotice>,
    label: &'static str,
    mut predicate: F,
) -> Result<AgentNotice, MockError>
where
    F: FnMut(&AgentNotice) -> bool,
{
    loop {
        match notices.recv().await {
            Ok(notice) if predicate(&notice) => return Ok(notice),
            Ok(_) => {}
            Err(_) => return Err(MockError::Check(label)),
        }
    }
}
