#![expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]

mod agent_common;

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use friday_core::agent::{AgentNotice, AgentPhase, VisualNarration};
use friday_core::memory::MemoryModel;
use friday_core::talk::{GestureEvent, PhrasePosition, WakeMatch};
use friday_core::voice::{CloseReason, VoiceEvent, VoiceInput};
use serde_json::json;

use agent_common::{CountingMemoryModel, spawn_harness};

#[tokio::test(start_paused = true)]
async fn passive_recall_runs_per_turn_and_deduplicates_recalled_notes() {
    let h = spawn_harness(true, None, None);
    assert!(h.memory.add(
        "fact",
        "Kristian lives in Finnoy and uses Zed editor for Rust",
        Some("Editor preference"),
        false
    ));
    let mut notices = h.agent.subscribe_notices();
    h.agent.start();
    h.factory.ready.store(true, Ordering::Release);
    h.tx.send(VoiceEvent::Ready { resumed: false })
        .await
        .unwrap();
    assert_eq!(
        notices.recv().await.unwrap(),
        AgentNotice::Ready { resumed: false }
    );

    h.tx.send(VoiceEvent::InputText("which editor Zed Rust".to_owned()))
        .await
        .unwrap();
    h.tx.send(VoiceEvent::UserStoppedSpeaking).await.unwrap();
    tokio::time::advance(Duration::from_millis(10)).await;
    tokio::task::yield_now().await;

    let contexts: Vec<String> = h
        .factory
        .sent
        .lock()
        .unwrap()
        .iter()
        .filter_map(|input| match input {
            VoiceInput::Context(ctx) => Some(ctx.clone()),
            _ => None,
        })
        .collect();
    assert_eq!(contexts.len(), 1);
    assert!(contexts.first().is_some_and(|c| c.contains("Zed")));

    h.tx.send(VoiceEvent::UserStoppedSpeaking).await.unwrap();
    tokio::time::advance(Duration::from_millis(10)).await;
    let contexts_after = h
        .factory
        .sent
        .lock()
        .unwrap()
        .iter()
        .filter(|input| matches!(input, VoiceInput::Context(_)))
        .count();
    assert_eq!(contexts_after, 1);
    h.agent.shutdown().await;
}

#[tokio::test(start_paused = true)]
async fn interactive_idle_close_fires_after_30s_and_error_resets_after_6s() {
    let h = spawn_harness(false, None, None);
    let mut notices = h.agent.subscribe_notices();
    h.agent.handle_gesture(GestureEvent::Toggle);
    h.factory.ready.store(true, Ordering::Release);
    h.tx.send(VoiceEvent::Ready { resumed: false })
        .await
        .unwrap();
    assert_eq!(
        notices.recv().await.unwrap(),
        AgentNotice::Ready { resumed: false }
    );

    tokio::time::advance(Duration::from_secs(31)).await;
    assert_eq!(
        notices.recv().await.unwrap(),
        AgentNotice::Ended("nobody talked for 30 s".to_owned())
    );
    assert_eq!(h.agent.state().phase, AgentPhase::Idle);

    h.agent.handle_wake(WakeMatch {
        transcript: "Hey Friday".to_owned(),
        position: PhrasePosition::Trailing,
        preroll: vec![0.2; 160],
    });
    tokio::task::yield_now().await;
    assert_eq!(h.agent.state().phase, AgentPhase::Connecting);
    h.agent.shutdown().await;

    let h2 = spawn_harness(true, None, None);
    let mut n2 = h2.agent.subscribe_notices();
    h2.agent.start();
    h2.factory.ready.store(true, Ordering::Release);
    h2.tx
        .send(VoiceEvent::Closed(CloseReason::Policy(
            "quota spent".to_owned(),
        )))
        .await
        .unwrap();
    assert!(matches!(n2.recv().await.unwrap(), AgentNotice::Ended(_)));
    assert_eq!(
        n2.recv().await.unwrap(),
        AgentNotice::Failed("quota spent".to_owned())
    );
    assert_eq!(h2.agent.state().phase, AgentPhase::Error);
    tokio::time::advance(Duration::from_secs(6)).await;
    tokio::task::yield_now().await;
    assert_eq!(h2.agent.state().phase, AgentPhase::Idle);
    h2.agent.shutdown().await;
}

#[tokio::test(start_paused = true)]
async fn end_conversation_waits_for_playback_and_background_memory_settles() {
    let model = Arc::new(CountingMemoryModel {
        calls: AtomicUsize::new(0),
    });
    let model_dyn: Arc<dyn MemoryModel> = model.clone();
    let h = spawn_harness(false, None, Some(model_dyn));
    let mut notices = h.agent.subscribe_notices();

    h.agent.start();
    h.factory.ready.store(true, Ordering::Release);
    h.tx.send(VoiceEvent::Ready { resumed: false })
        .await
        .unwrap();
    let _ready = notices.recv().await.unwrap();

    h.agent.say("Goodbye Friday, talk later!");
    h.tx.send(VoiceEvent::ToolCalls(vec![
        serde_json::from_value(json!({ "id": "e1", "name": "end_conversation", "args": {} }))
            .unwrap(),
    ]))
    .await
    .unwrap();
    tokio::time::advance(Duration::from_millis(10)).await;
    h.tx.send(VoiceEvent::OutputText("See you soon!".to_owned()))
        .await
        .unwrap();
    h.tx.send(VoiceEvent::Audio(vec![0, 12, 0, 24]))
        .await
        .unwrap();
    h.tx.send(VoiceEvent::TurnComplete).await.unwrap();
    assert!(matches!(
        notices.recv().await.unwrap(),
        AgentNotice::FirstSound { .. }
    ));
    assert!(matches!(
        notices.recv().await.unwrap(),
        AgentNotice::Exchange { .. }
    ));
    assert!(h.agent.metrics().await.is_active);

    h.audio.playing.store(false, Ordering::Relaxed);
    h.agent.notify_playback_finished();
    assert_eq!(
        notices.recv().await.unwrap(),
        AgentNotice::Ended("Friday ended it (end_conversation)".to_owned())
    );
    h.agent.settle().await;
    assert!(model.calls.load(Ordering::Relaxed) >= 2);
    h.agent.shutdown().await;
}

#[test]
fn visual_narration_queues_cue_until_turn_completes() {
    let mut vn = VisualNarration::start("call-1".to_owned(), "computer_use_drive".to_owned());
    assert!(vn.active());
    vn.done = true;
    vn.queue_cue(json!({ "status": "ok", "say": "All done." }));
    assert!(vn.take_ready_cue(true).is_none());
    let cue = vn.on_turn_complete(false);
    assert!(cue.is_some());
    assert!(vn.speaking);
    vn.note_output_text();
    assert!(vn.on_turn_complete(false).is_none());
    assert!(!vn.active());
}
