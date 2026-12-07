use base64::{Engine as _, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::time::timeout;

use crate::FridayHome;
use crate::log::Log;

use super::selftest_mock::{
    BOUND, MockError, accept_and_setup, audio_reply, check, expect_close, loud_pcm, recv_json,
    send_json, spawn_live_agent, wait_notice,
};
use super::types::{AgentNotice, AgentPhase};

pub(super) async fn run_voice(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        let audio = recv_json(&mut socket, "voice audio chunk").await?;
        check(
            audio.pointer("/realtimeInput/audio/data").is_some(),
            "voice audio payload",
        )?;
        send_json(
            &mut socket,
            &json!({ "voiceActivity": { "type": "ACTIVITY_END" } }),
        )
        .await?;
        send_json(
            &mut socket,
            &audio_reply("Hey Friday, what is two plus two?", "Four."),
        )
        .await?;
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "voice ready", |n| {
            matches!(n, AgentNotice::Ready { resumed: false })
        })
        .await?;
        agent.send_audio(loud_pcm(3_200));
        let exchange = wait_notice(&mut notices, "voice exchange", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        let AgentNotice::Exchange { user, assistant } = exchange else {
            return Err(MockError::Check("voice exchange shape"));
        };
        let metrics = agent.metrics().await;
        agent.end("done");
        let _ended = wait_notice(&mut notices, "voice ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        agent.shutdown().await;
        check(
            user.to_lowercase().contains("friday")
                && assistant == "Four."
                && metrics.audio_bytes_received > 0,
            "voice assertions",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("voice deadline"))??;
    Ok(())
}

pub(super) async fn run_end_mid_turn(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        let text = recv_json(&mut socket, "end-mid-turn text").await?;
        check(
            text.pointer("/realtimeInput/text")
                .and_then(Value::as_str)
                .is_some_and(|s| s.contains("fox")),
            "end-mid-turn prompt",
        )?;
        let pcm_b64 = STANDARD.encode([0u8, 12, 0, 24]);
        send_json(
            &mut socket,
            &json!({
                "serverContent": {
                    "outputTranscription": { "text": "Once upon a time, a fox learned to sail." },
                    "modelTurn": {
                        "parts": [{
                            "inlineData": { "mimeType": "audio/pcm;rate=24000", "data": pcm_b64 }
                        }]
                    }
                }
            }),
        )
        .await?;
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "end-mid-turn ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent.say("Tell me a long story about a fox who learns to sail.");
        let _sound = wait_notice(&mut notices, "end-mid-turn first sound", |n| {
            matches!(n, AgentNotice::FirstSound { .. })
        })
        .await?;
        agent.end("you closed it");
        let exchange = wait_notice(&mut notices, "end-mid-turn exchange", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        let ended = wait_notice(&mut notices, "end-mid-turn ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        let phase = agent.state().phase;
        agent.shutdown().await;
        check(
            matches!(exchange, AgentNotice::Exchange { user, assistant } if user.contains("fox") && assistant.contains("fox"))
                && ended == AgentNotice::Ended("you closed it".to_owned())
                && phase == AgentPhase::Idle,
            "end-mid-turn assertions",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("end-mid-turn deadline"))??;
    Ok(())
}

pub(super) async fn run_noise(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        for idx in 1..=3 {
            send_json(
                &mut socket,
                &json!({
                    "toolCall": {
                        "functionCalls": [{
                            "id": format!("noise-{idx}"),
                            "name": "ignore_audio",
                            "args": {}
                        }]
                    }
                }),
            )
            .await?;
            if idx < 3 {
                let resp = recv_json(&mut socket, "ignore_audio response").await?;
                let status = resp
                    .pointer("/toolResponse/functionResponses/0/response/status")
                    .and_then(Value::as_str);
                check(status == Some("ok"), "ignore_audio status ok")?;
            }
        }
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "noise ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        let ended = wait_notice(&mut notices, "noise ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        let metrics = agent.metrics().await;
        agent.shutdown().await;
        check(
            ended == AgentNotice::Ended("only background noise".to_owned()) && !metrics.is_active,
            "noise assertions",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("noise deadline"))??;
    Ok(())
}

pub(super) fn run_isolated<F, Fut>(parent: &FridayHome, name: &str, f: F) -> bool
where
    F: FnOnce(FridayHome) -> Fut + Send + 'static,
    Fut: std::future::Future<Output = Result<(), MockError>>,
{
    let parent_path = parent.path().to_path_buf();
    let label = name.to_owned();
    let result = std::thread::spawn(move || -> Result<(), MockError> {
        let scratch = tempfile::tempdir_in(&parent_path)?;
        let home = FridayHome::resolve_with(scratch.path().to_str(), None)?;
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()?;
        rt.block_on(f(home))
    })
    .join();
    match result {
        Ok(Ok(())) => true,
        Ok(Err(err)) => {
            Log::write(&format!("{label} selftest: {err}"));
            eprintln!("{label} selftest failed: {err}");
            false
        }
        Err(_) => {
            eprintln!("{label} selftest thread panicked");
            false
        }
    }
}
