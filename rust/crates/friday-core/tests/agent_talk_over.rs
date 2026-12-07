#![expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]

mod agent_common;

use std::sync::Arc;
use std::sync::atomic::Ordering;
use std::time::Duration;

use friday_core::agent::{AgentPhase, ScreenCapture};
use friday_core::voice::{VoiceEvent, VoiceInput};
use serde_json::json;
use tokio::sync::Notify;

use agent_common::{BlockingScreen, loud_pcm, spawn_harness};

#[tokio::test(start_paused = true)]
async fn talk_over_cancels_running_tools_and_drops_trailing_audio() {
    let started = Arc::new(Notify::new());
    let release = Arc::new(Notify::new());
    let screen: Arc<dyn ScreenCapture> = Arc::new(BlockingScreen {
        started: Arc::clone(&started),
        release: Arc::clone(&release),
    });
    let h = spawn_harness(false, Some(screen), None);
    let mut notices = h.agent.subscribe_notices();

    h.agent.start();
    h.factory.ready.store(true, Ordering::Release);
    h.tx.send(VoiceEvent::Ready { resumed: false })
        .await
        .unwrap();
    let _ready = notices.recv().await.unwrap();

    h.tx.send(VoiceEvent::OutputText(
        "The fjords of Norway were carved by glaciers over thousands of years.".to_owned(),
    ))
    .await
    .unwrap();
    h.tx.send(VoiceEvent::Audio(vec![0, 10, 0, 20]))
        .await
        .unwrap();
    tokio::task::yield_now().await;
    assert_eq!(h.agent.state().phase, AgentPhase::Speaking);
    let bytes_before_cut = h.audio.played_bytes.load(Ordering::Relaxed);

    h.tx.send(VoiceEvent::ToolCalls(vec![
        serde_json::from_value(json!({ "id": "s1", "name": "look_at_screen", "args": {} }))
            .unwrap(),
    ]))
    .await
    .unwrap();
    started.notified().await;
    tokio::task::yield_now().await;
    assert_eq!(h.agent.state().phase, AgentPhase::Acting);

    h.agent.send_audio(loud_pcm(16_000));
    tokio::time::advance(Duration::from_millis(5)).await;
    tokio::task::yield_now().await;
    h.agent.send_audio(loud_pcm(16_000));
    tokio::time::advance(Duration::from_millis(5)).await;
    tokio::task::yield_now().await;

    assert!(h.audio.flushes.load(Ordering::Relaxed) >= 1);
    assert_eq!(h.agent.state().phase, AgentPhase::Listening);
    assert_eq!(h.agent.state().action_text, "");

    release.notify_waiters();
    tokio::time::advance(Duration::from_millis(10)).await;
    let tool_responses_sent = h
        .factory
        .sent
        .lock()
        .unwrap()
        .iter()
        .any(|input| matches!(input, VoiceInput::ToolResponses { .. }));
    assert!(
        !tool_responses_sent,
        "cancelled tool call must not send stale ToolResponses"
    );

    h.tx.send(VoiceEvent::Audio(vec![0, 30, 0, 40]))
        .await
        .unwrap();
    tokio::task::yield_now().await;
    assert_eq!(
        h.audio.played_bytes.load(Ordering::Relaxed),
        bytes_before_cut
    );

    let replayed = h
        .factory
        .sent
        .lock()
        .unwrap()
        .iter()
        .any(|input| matches!(input, VoiceInput::Audio(_)));
    assert!(replayed);
    h.agent.shutdown().await;
}
