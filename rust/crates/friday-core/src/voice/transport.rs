use std::sync::Arc;
use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use serde_json::Value;
use tokio::net::TcpStream;
use tokio::time::timeout;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::{HeaderValue, header::AUTHORIZATION};
use tokio_tungstenite::tungstenite::protocol::{
    CloseFrame, WebSocketConfig, frame::coding::CloseCode,
};
use tokio_tungstenite::tungstenite::{Error, Message};
use tokio_tungstenite::{
    Connector, MaybeTlsStream, WebSocketStream, connect_async_tls_with_config,
};

use crate::account::{Account, HostTrust, LiveRequest, SealedTransport};

use super::CloseReason;

pub(super) type Socket = WebSocketStream<MaybeTlsStream<TcpStream>>;

const MAX_MESSAGE: usize = 32 * 1024 * 1024;
const OPEN_TIMEOUT: Duration = Duration::from_secs(60);
const CLOSE_TIMEOUT: Duration = Duration::from_secs(1);

pub(super) async fn connect(account: &Account) -> Result<Socket, CloseReason> {
    timeout(OPEN_TIMEOUT, async {
        let request = account
            .live_request()
            .await
            .map_err(|error| CloseReason::Request(error.to_string()))?;
        upgrade(request, account).await
    })
    .await
    .map_err(|_| CloseReason::Transport("connection timed out".to_owned()))?
}

fn connector(
    request: &LiveRequest,
    sealed: &SealedTransport,
    settings: &crate::Settings,
) -> Result<Connector, CloseReason> {
    let mut origin = request.url.clone();
    let scheme = match origin.scheme() {
        "wss" => "https",
        "ws" => "http",
        _ => return Err(CloseReason::Request("invalid Live URL".to_owned())),
    };
    origin
        .set_scheme(scheme)
        .map_err(|()| CloseReason::Request("invalid Live origin".to_owned()))?;
    let trust = sealed
        .ensure_allowed_host(&origin, settings)
        .map_err(|error| CloseReason::Request(error.to_string()))?;
    match (trust, request.url.scheme()) {
        (HostTrust::Sealed, "wss") => Ok(Connector::Rustls(sealed.cloud().pinned_tls_config())),
        (HostTrust::UserConfiguredCustom, "ws") => Ok(Connector::Plain),
        (HostTrust::UserConfiguredCustom, "wss") => {
            let roots =
                rustls::RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
            #[expect(
                deprecated,
                reason = "The workspace uses ring; avoid aws-lc-rs build tools"
            )]
            let provider = rustls::crypto::ring::default_provider();
            let mut config = rustls::ClientConfig::builder_with_provider(Arc::new(provider))
                .with_safe_default_protocol_versions()
                .map_err(|_| CloseReason::Request("invalid custom TLS configuration".to_owned()))?
                .with_root_certificates(roots)
                .with_no_client_auth();
            config.alpn_protocols = vec![b"http/1.1".to_vec()];
            Ok(Connector::Rustls(Arc::new(config)))
        }
        _ => Err(CloseReason::Request("invalid WebSocket scheme".to_owned())),
    }
}

async fn upgrade(request: LiveRequest, account: &Account) -> Result<Socket, CloseReason> {
    let connector = connector(&request, account.sealed(), &account.settings)?;
    let mut upgrade = request
        .url
        .as_str()
        .into_client_request()
        .map_err(|_| CloseReason::Request("invalid WebSocket request".to_owned()))?;
    let mut authorization = HeaderValue::from_str(request.authorization.expose())
        .map_err(|_| CloseReason::Request("invalid authorization header".to_owned()))?;
    authorization.set_sensitive(true);
    upgrade.headers_mut().insert(AUTHORIZATION, authorization);
    let config = WebSocketConfig::default()
        .max_message_size(Some(MAX_MESSAGE))
        .max_frame_size(Some(MAX_MESSAGE))
        .max_write_buffer_size(MAX_MESSAGE);
    connect_async_tls_with_config(upgrade, Some(config), true, Some(connector))
        .await
        .map(|(socket, _)| socket)
        .map_err(|error| match error {
            Error::Http(response) if response.status().as_u16() == 429 => CloseReason::UsageSpent,
            Error::Http(response) if response.status().is_client_error() => {
                CloseReason::Refused(response.status().as_u16())
            }
            Error::Io(error) => CloseReason::Transport(error.kind().to_string()),
            _ => CloseReason::Transport("WebSocket upgrade failed".to_owned()),
        })
}

pub(super) async fn send(socket: &mut Socket, message: Value) -> Result<(), CloseReason> {
    socket
        .send(Message::Text(message.to_string().into()))
        .await
        .map_err(|_| CloseReason::Disconnected(1006))
}

pub(super) async fn close(socket: &mut Socket) {
    let _handshake = timeout(CLOSE_TIMEOUT, async {
        socket
            .close(Some(CloseFrame {
                code: CloseCode::Normal,
                reason: "".into(),
            }))
            .await?;
        while let Some(message) = socket.next().await {
            if matches!(message?, Message::Close(_)) {
                break;
            }
        }
        Ok::<(), Error>(())
    })
    .await;
}

pub(super) fn peer_closed(frame: Option<CloseFrame>) -> CloseReason {
    match frame {
        Some(frame) if frame.code == CloseCode::Policy => {
            if frame.reason.is_empty() {
                CloseReason::Refused(0)
            } else {
                CloseReason::Policy(frame.reason.to_string())
            }
        }
        Some(frame) => CloseReason::Disconnected(u16::from(frame.code)),
        None => CloseReason::Disconnected(1005),
    }
}

#[cfg(test)]
#[expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]
mod tests {
    use std::collections::{BTreeMap, BTreeSet};

    use friday_cloud::SealedService;
    use url::Url;

    use crate::{FridayHome, SecretString, Settings};

    use super::*;

    #[test]
    fn sealed_gateway_cannot_select_an_unpinned_connector() {
        let scratch = tempfile::tempdir().unwrap();
        let home = FridayHome::resolve_with(scratch.path().to_str(), None).unwrap();
        let settings = Settings::load(&home, BTreeMap::new()).unwrap();
        let base = Url::parse("https://127.0.0.1:8943").unwrap();
        let plaintext = Url::parse("http://127.0.0.1:8943").unwrap();
        let sealed = SealedTransport::with_services(
            vec![
                SealedService::new(base, BTreeSet::new()),
                SealedService::new(plaintext, BTreeSet::new()),
            ],
            None,
        )
        .unwrap();
        settings
            .set_custom_gateway_url("https://127.0.0.1:8943")
            .unwrap();
        let mut req = LiveRequest {
            url: Url::parse("wss://127.0.0.1:8943/v1/live").unwrap(),
            authorization: SecretString::new("Bearer fixture".to_owned()),
        };
        assert!(matches!(connector(&req, &sealed, &settings),
            Ok(Connector::Rustls(config)) if Arc::ptr_eq(&config, &sealed.cloud().pinned_tls_config())));
        req.url.set_scheme("ws").unwrap();
        settings
            .set_custom_gateway_url("http://127.0.0.1:8943")
            .unwrap();
        assert!(connector(&req, &sealed, &settings).is_err());
    }
}
