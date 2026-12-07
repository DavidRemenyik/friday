#![expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]

use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use tokio::io::AsyncReadExt as _;
use tokio::net::TcpListener;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::protocol::{CloseFrame, frame::coding::CloseCode};

use crate::FridayHome;

use super::mock::{self, MockSocket};
use super::{CloseReason, LiveSession, VoiceEvent, VoiceInput, VoiceSession};

const BOUND: Duration = Duration::from_secs(8);

fn home(scratch: &tempfile::TempDir) -> FridayHome {
    FridayHome::resolve_with(scratch.path().to_str(), None).unwrap()
}

async fn client(scratch: &tempfile::TempDir) -> (TcpListener, LiveSession) {
    let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let account = mock::account(&home(scratch), &server).unwrap();
    (server, LiveSession::open(account, mock::options()))
}

async fn setup_complete(server: &TcpListener, handle: Option<&str>) -> MockSocket {
    let mut socket = mock::accept(server).await.unwrap();
    let frame = socket.next().await.unwrap().unwrap();
    let setup: Value = serde_json::from_slice(&frame.into_data()).unwrap();
    let resume = handle.map_or_else(|| json!({}), |handle| json!({"handle":handle}));
    assert_eq!(setup.pointer("/setup/sessionResumption"), Some(&resume));
    socket
        .send(mock::text(&json!({"setupComplete":{}})))
        .await
        .unwrap();
    socket
}

#[tokio::test]
async fn swift_setup_and_voice_turn_round_trip() {
    let scratch = tempfile::tempdir().unwrap();
    mock::exchange(&home(&scratch)).await.unwrap();
}

#[tokio::test]
async fn go_away_resumes_and_mid_turn_policy_close_is_terminal() {
    let scratch = tempfile::tempdir().unwrap();
    tokio::time::timeout(BOUND, async {
        let (server, mut session) = client(&scratch).await;
        tokio::join!(
            async {
                let mut socket = setup_complete(&server, None).await;
                socket
                    .send(mock::text(&json!({
                        "sessionResumptionUpdate":{"resumable":true,"newHandle":"test-handle"},
                        "goAway":{"timeLeft":"2s"},
                        "serverContent":{"turnComplete":true}
                    })))
                    .await
                    .unwrap();
                assert!(matches!(socket.next().await, Some(Ok(Message::Close(_)))));
                socket.flush().await.unwrap();
                let mut resumed = setup_complete(&server, Some("test-handle")).await;
                mock::read_json(
                    &mut resumed,
                    json!({"realtimeInput":{"text":"Hello"}}),
                    "resumed text",
                )
                .await
                .unwrap();
                resumed
                    .send(mock::text(
                        &json!({"serverContent":{"outputTranscription":{"text":"partial"}}}),
                    ))
                    .await
                    .unwrap();
                resumed
                    .close(Some(CloseFrame {
                        code: CloseCode::Policy,
                        reason: "fixture quota".into(),
                    }))
                    .await
                    .unwrap();
                assert!(matches!(resumed.next().await, Some(Ok(Message::Close(_)))));
            },
            async {
                assert_eq!(
                    session.next_event().await,
                    Some(VoiceEvent::Ready { resumed: false })
                );
                assert_eq!(
                    session.next_event().await,
                    Some(VoiceEvent::Ready { resumed: true })
                );
                assert_eq!(session.reconnects(), 1);
                session.send(VoiceInput::Text("Hello".to_owned())).unwrap();
                assert_eq!(
                    session.next_event().await,
                    Some(VoiceEvent::OutputText("partial".to_owned()))
                );
                assert_eq!(
                    session.next_event().await,
                    Some(VoiceEvent::Closed(CloseReason::Policy(
                        "fixture quota".to_owned()
                    )))
                );
                assert_eq!(session.next_event().await, None);
                assert!(!session.is_ready());
                session.close().await;
            }
        );
    })
    .await
    .unwrap();
}

#[tokio::test]
async fn close_cancels_an_upgrade_that_never_replies() {
    let scratch = tempfile::tempdir().unwrap();
    tokio::time::timeout(BOUND, async {
        let (server, mut session) = client(&scratch).await;
        let (mut stream, _) = server.accept().await.unwrap();
        let mut request = Vec::new();
        while !request.ends_with(b"\r\n\r\n") {
            request.push(stream.read_u8().await.unwrap());
        }
        session.close().await;
        let mut remaining = Vec::new();
        assert_eq!(stream.read_to_end(&mut remaining).await.unwrap(), 0);
        assert_eq!(session.next_event().await, None);
        assert_eq!(session.reconnects(), 0);
    })
    .await
    .unwrap();
}

#[tokio::test]
async fn server_that_drops_the_mid_turn_socket_reconnects_without_turn_complete() {
    let scratch = tempfile::tempdir().unwrap();
    tokio::time::timeout(BOUND, async {
        let (server, mut session) = client(&scratch).await;
        tokio::join!(
            async {
                let mut socket = setup_complete(&server, None).await;
                mock::read_json(
                    &mut socket,
                    json!({"realtimeInput":{"text":"Hello"}}),
                    "first turn",
                )
                .await
                .unwrap();
                drop(socket);
                let mut retry = setup_complete(&server, None).await;
                assert!(matches!(retry.next().await, Some(Ok(Message::Close(_)))));
                retry.flush().await.unwrap();
            },
            async {
                assert_eq!(
                    session.next_event().await,
                    Some(VoiceEvent::Ready { resumed: false })
                );
                session.send(VoiceInput::Text("Hello".to_owned())).unwrap();
                assert_eq!(session.next_event().await, Some(VoiceEvent::Reconnecting));
                assert_eq!(
                    session.next_event().await,
                    Some(VoiceEvent::Ready { resumed: false })
                );
                session.close().await;
            }
        );
    })
    .await
    .unwrap();
}
