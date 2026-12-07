use std::sync::Arc;
use std::time::Duration;

use base64::{Engine as _, engine::general_purpose::STANDARD};
use serde_json::json;
use tokio::net::TcpListener;
use tokio::time::timeout;

use crate::FridayHome;

use super::ports::{AgentFuture, TalkOverTranscriber};
use super::selftest_mock::{
    BOUND, MockError, accept_and_setup, audio_reply, check, expect_close, loud_pcm, recv_json,
    send_json, spawn_live_agent, wait_notice, wait_notice_unbounded,
};
use super::talk_over::talks_over;
use super::types::{AgentNotice, AgentPhase};

pub(super) async fn run_idle(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) =
        spawn_live_agent(home, &listener, Some(Duration::from_secs(6)), None)?;
    let server = tokio::spawn(async move {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        let _prompt = recv_json(&mut socket, "idle prompt").await?;
        send_json(
            &mut socket,
            &audio_reply("Say hi in three words.", "Hi there friend."),
        )
        .await?;
        expect_close(&mut socket).await
    });
    agent.start();
    let _ready = wait_notice(&mut notices, "idle ready", |n| {
        matches!(n, AgentNotice::Ready { .. })
    })
    .await?;
    agent.say("Say hi in three words.");
    let _ex = wait_notice(&mut notices, "idle exchange", |n| {
        matches!(n, AgentNotice::Exchange { .. })
    })
    .await?;
    tokio::time::pause();
    tokio::time::advance(Duration::from_secs(7)).await;
    let ended = wait_notice_unbounded(&mut notices, "idle ended", |n| {
        matches!(n, AgentNotice::Ended(_))
    })
    .await?;
    tokio::time::resume();
    let phase = agent.state().phase;
    agent.shutdown().await;
    let _server = timeout(BOUND, server).await;
    check(
        ended == AgentNotice::Ended("nobody talked for 6 s".to_owned())
            && phase == AgentPhase::Idle,
        "idle assertions",
    )
}

#[derive(Debug)]
struct ScriptedTranscriber(&'static str);

impl TalkOverTranscriber for ScriptedTranscriber {
    fn transcribe(&self, _samples_16k: Vec<f32>) -> AgentFuture<'_, Result<String, String>> {
        let text = self.0.to_owned();
        Box::pin(async move { Ok(text) })
    }
}

fn check_talks_over_rules() -> Result<(), MockError> {
    let own_words = !talks_over("digital", "Let me spin you a yarn about digital pioneers")
        && !talks_over(
            "weaving a mad",
            "weaving tales of mainframes, a mad symphony of logic gates",
        )
        && !talks_over(
            "And the money up button should not get up.",
            "I keep talking for several seconds, and the microphone should not hear me at all.",
        )
        && talks_over(
            "Stop, what's two plus two?",
            "The fjords of Norway were carved by glaciers over thousands of years",
        );
    check(own_words, "talks_over pure rules")
}

pub(super) async fn run_talk_over(home: &FridayHome) -> Result<(), MockError> {
    check_talks_over_rules()?;
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let stt: Arc<dyn TalkOverTranscriber> =
        Arc::new(ScriptedTranscriber("Stop, what is two plus two?"));
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, Some(stt))?;
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        let _prompt = recv_json(&mut socket, "talk-over prompt").await?;
        let pcm_b64 = STANDARD.encode([0u8, 12, 0, 24]);
        send_json(
            &mut socket,
            &json!({
                "serverContent": {
                    "outputTranscription": { "text": "The fjords of Norway were carved by glaciers over thousands of years." },
                    "modelTurn": {
                        "parts": [{
                            "inlineData": { "mimeType": "audio/pcm;rate=24000", "data": pcm_b64 }
                        }]
                    }
                }
            }),
        )
        .await?;
        let replayed = recv_json(&mut socket, "talk-over replayed audio").await?;
        check(
            replayed.pointer("/realtimeInput/audio/data").is_some(),
            "talk-over replayed audio chunk",
        )?;
        send_json(
            &mut socket,
            &json!({
                "serverContent": {
                    "modelTurn": {
                        "parts": [{
                            "inlineData": { "mimeType": "audio/pcm;rate=24000", "data": pcm_b64 }
                        }]
                    },
                    "turnComplete": true
                }
            }),
        )
        .await?;
        send_json(
            &mut socket,
            &audio_reply("Stop, what is two plus two?", "Four."),
        )
        .await?;
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "talk-over ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent.say("Tell me a long story about the fjords of Norway.");
        let _sound = wait_notice(&mut notices, "talk-over first sound", |n| {
            matches!(n, AgentNotice::FirstSound { .. })
        })
        .await?;
        agent.send_audio(loud_pcm(16_000));
        tokio::task::yield_now().await;
        agent.send_audio(loud_pcm(16_000));
        let mut answered_four = false;
        for _ in 0..3 {
            let notice = wait_notice(&mut notices, "talk-over exchange", |n| {
                matches!(n, AgentNotice::Exchange { .. })
            })
            .await?;
            if let AgentNotice::Exchange { assistant, .. } = notice
                && assistant.to_lowercase().contains("four")
            {
                answered_four = true;
                break;
            }
        }
        agent.end("done");
        let _ended = wait_notice(&mut notices, "talk-over ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        agent.shutdown().await;
        check(answered_four, "talk-over answered four")
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("talk-over deadline"))??;
    Ok(())
}
