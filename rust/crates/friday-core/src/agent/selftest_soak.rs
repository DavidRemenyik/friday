use std::sync::Arc;
use std::time::Duration;

use base64::{Engine as _, engine::general_purpose::STANDARD};
use futures_util::StreamExt as _;
use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::time::{Instant, timeout};

use crate::FridayHome;
use crate::memory::{Memory, current_platform};

use super::actor::AgentDeps;
use super::handle::AgentHandle;
use super::ports::{AgentFuture, LiveSessionFactory, ScreenCapture};
use super::selftest_mock::{
    BOUND, MockError, MockSocket, accept, accept_and_setup, audio_reply, check, expect_close,
    mock_account, recv_json, send_json, spawn_live_agent, wait_notice,
};
use super::types::{AgentConfig, AgentNotice};

pub(super) async fn run_web_search(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        let _p1 = recv_json(&mut socket, "web-search prompt 1").await?;
        let pcm_b64 = STANDARD.encode([0u8, 12, 0, 24, 0, 12, 0, 24]);
        send_json(
            &mut socket,
            &json!({
                "serverContent": {
                    "groundingMetadata": { "webSearchQueries": ["latest released version of Bun"] },
                    "inputTranscription": { "text": "Search the web for Bun." },
                    "outputTranscription": { "text": "The latest released version of Bun is 1.4." },
                    "modelTurn": {
                        "parts": [{ "inlineData": { "mimeType": "audio/pcm;rate=24000", "data": pcm_b64 } }]
                    },
                    "turnComplete": true
                }
            }),
        )
        .await?;
        let _p2 = recv_json(&mut socket, "web-search prompt 2").await?;
        send_json(
            &mut socket,
            &json!({
                "toolCall": {
                    "functionCalls": [{
                        "id": "guide-1",
                        "name": "friday_guide",
                        "args": { "topic": "talk" }
                    }]
                }
            }),
        )
        .await?;
        let resp = recv_json(&mut socket, "friday_guide response").await?;
        let status = resp
            .pointer("/toolResponse/functionResponses/0/response/status")
            .and_then(Value::as_str);
        check(status == Some("ok"), "friday_guide status ok")?;
        send_json(
            &mut socket,
            &audio_reply(
                "Check Friday's guide for how the talk key works.",
                "Tap the talk key to talk, or hold it for push-to-talk.",
            ),
        )
        .await?;
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "web-search ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent.say("Search the web right now for the latest released version of Bun and answer in one short sentence.");
        let first = wait_notice(&mut notices, "web-search exchange 1", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.say(
            "Check Friday's guide for how the talk key works and answer in one short sentence.",
        );
        let second = wait_notice(&mut notices, "web-search exchange 2", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        let metrics = agent.metrics().await;
        agent.end("done");
        let _ended = wait_notice(&mut notices, "web-search ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        agent.shutdown().await;
        check(
            metrics.audio_bytes_received > 0
                && matches!(first, AgentNotice::Exchange { assistant, .. } if !assistant.is_empty())
                && !metrics.web_search_queries.is_empty()
                && matches!(second, AgentNotice::Exchange { assistant, .. } if !assistant.is_empty())
                && metrics.tools_run.iter().any(|t| t == "friday_guide"),
            "web-search assertions",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("web-search deadline"))??;
    Ok(())
}

#[derive(Debug)]
struct StaticScreen(Vec<u8>);

impl ScreenCapture for StaticScreen {
    fn capture(&self, _max_width: u32, _quality: f32) -> AgentFuture<'_, Option<Vec<u8>>> {
        let bytes = self.0.clone();
        Box::pin(async move { Some(bytes) })
    }
}

async fn recv_text_skipping_frames(
    socket: &mut MockSocket,
    label: &'static str,
) -> Result<Value, MockError> {
    loop {
        let msg = recv_json(socket, label).await?;
        if msg.pointer("/realtimeInput/text").is_some() {
            return Ok(msg);
        }
    }
}

pub(super) async fn run_soak(home: &FridayHome, seconds: f64) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (settings, account) = mock_account(home, &listener)?;
    let memory = Arc::new(Memory::new(home.path()));
    let factory = Arc::new(LiveSessionFactory::new(account, None));
    let mut deps = AgentDeps::headless(settings, memory, factory);
    deps.screen = Arc::new(StaticScreen(vec![0xFF, 0xD8, 0xFF, 0xD9]));
    let agent = AgentHandle::spawn(AgentConfig::headless(current_platform()), deps);
    let mut notices = agent.subscribe_notices();
    let target = Duration::from_secs_f64(seconds.max(1.0));
    let server = tokio::spawn(async move {
        let mut s1 = accept_and_setup(&listener, Some(false)).await?;
        send_json(
            &mut s1,
            &json!({ "sessionResumptionUpdate": { "newHandle": "soak-handle-1", "resumable": true } }),
        )
        .await?;
        let _p1 = recv_text_skipping_frames(&mut s1, "soak prompt 1").await?;
        send_json(
            &mut s1,
            &audio_reply("The code word is pineapple forty-two.", "Okay."),
        )
        .await?;
        while let Some(Ok(_)) = s1.next().await {}

        let mut s2 = accept(&listener).await?;
        let setup2 = recv_json(&mut s2, "soak reconnect setup").await?;
        let resumed_handle = setup2
            .pointer("/setup/sessionResumption/handle")
            .and_then(Value::as_str)
            == Some("soak-handle-1");
        send_json(&mut s2, &json!({ "setupComplete": {} })).await?;
        let _p2 = recv_text_skipping_frames(&mut s2, "soak prompt 2").await?;
        let reply = if resumed_handle {
            "The code word was pineapple forty-two."
        } else {
            "I lost the previous session."
        };
        send_json(&mut s2, &audio_reply("What was the code word?", reply)).await?;
        expect_close(&mut s2).await
    });

    let started = Instant::now();
    agent.start();
    let _ready = wait_notice(&mut notices, "soak ready", |n| {
        matches!(n, AgentNotice::Ready { resumed: false })
    })
    .await?;
    agent.say("The code word for this conversation is pineapple forty-two. Just say okay.");
    let _ex1 = wait_notice(&mut notices, "soak ex 1", |n| {
        matches!(n, AgentNotice::Exchange { .. })
    })
    .await?;
    agent.drop_connection();
    let back = wait_notice(&mut notices, "soak resumed", |n| {
        matches!(n, AgentNotice::Ready { .. })
    })
    .await?;
    let resumed = matches!(back, AgentNotice::Ready { resumed: true });
    tokio::time::pause();
    tokio::time::advance(target).await;
    let elapsed = started.elapsed();
    tokio::time::resume();
    agent.say("What was the code word I gave you at the start of this conversation?");
    let ex2 = wait_notice(&mut notices, "soak ex 2", |n| {
        matches!(n, AgentNotice::Exchange { .. })
    })
    .await?;
    let metrics = agent.metrics().await;
    agent.end("done");
    let _ended = wait_notice(&mut notices, "soak ended", |n| {
        matches!(n, AgentNotice::Ended(_))
    })
    .await?;
    agent.shutdown().await;
    let server_res = timeout(BOUND, server)
        .await
        .map_err(|_| MockError::Check("soak server deadline"))?;
    server_res.map_err(|_| MockError::Check("soak server join"))??;
    check(
        resumed
            && elapsed >= target
            && metrics.frames_sent >= 1
            && matches!(ex2, AgentNotice::Exchange { assistant, .. } if assistant.to_lowercase().contains("pineapple")),
        "soak assertions",
    )
}
