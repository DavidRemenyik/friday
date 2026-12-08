use serde_json::json;
use tokio::net::TcpListener;
use tokio::time::timeout;

use crate::FridayHome;

use super::selftest_flows::{run_end_mid_turn, run_isolated, run_noise, run_voice};
use super::selftest_lasso::run_lasso_live;
use super::selftest_memory::{run_memory_read, run_memory_write};
use super::selftest_mock::{
    BOUND, MockError, accept_and_setup, audio_reply, check, expect_close, loud_pcm, recv_json,
    send_json, spawn_live_agent, wait_notice,
};
use super::selftest_soak::{run_soak, run_web_search};
use super::selftest_timing::{run_idle, run_talk_over};
use super::selftest_visual::run_draw_aloud;
use super::tools::refusal_selftest;
use super::types::AgentNotice;

pub(crate) fn refusal() -> bool {
    refusal_selftest()
}

pub(crate) async fn voice(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(&home, "voice", |h| async move { run_voice(&h).await })
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn push_to_talk(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(&home, "push-to-talk", |h| async move {
            run_push_to_talk(&h).await
        })
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn open_talk(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(
            &home,
            "open-talk",
            |h| async move { run_open_talk(&h).await },
        )
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn end_mid_turn(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(&home, "end-mid-turn", |h| async move {
            run_end_mid_turn(&h).await
        })
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn talk_over(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(
            &home,
            "talk-over",
            |h| async move { run_talk_over(&h).await },
        )
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn idle(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(&home, "idle", |h| async move { run_idle(&h).await })
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn noise(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(&home, "noise", |h| async move { run_noise(&h).await })
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn memory_write(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(&home, "memory-write", |h| async move {
            run_memory_write(&h).await
        })
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn memory_read(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(&home, "memory-read", |h| async move {
            run_memory_read(&h).await
        })
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn web_search(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(
            &home,
            "web-search",
            |h| async move { run_web_search(&h).await },
        )
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn soak(home: FridayHome, args: Vec<String>) -> bool {
    let seconds = args
        .iter()
        .find(|a| !a.starts_with('-'))
        .and_then(|s| s.parse::<f64>().ok())
        .unwrap_or(160.0);
    tokio::task::spawn_blocking(move || {
        run_isolated(&home, "soak", move |h| async move {
            run_soak(&h, seconds).await
        })
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn draw_aloud(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(
            &home,
            "draw-aloud",
            |h| async move { run_draw_aloud(&h).await },
        )
    })
    .await
    .unwrap_or(false)
}

pub(crate) async fn lasso_live(home: FridayHome) -> bool {
    tokio::task::spawn_blocking(move || {
        run_isolated(
            &home,
            "lasso-live",
            |h| async move { run_lasso_live(&h).await },
        )
    })
    .await
    .unwrap_or(false)
}

async fn ptt_turn(
    socket: &mut super::selftest_mock::MockSocket,
    user: &str,
    reply: &str,
) -> Result<(), MockError> {
    let chunk = recv_json(socket, "ptt audio").await?;
    check(
        chunk.pointer("/realtimeInput/audio/data").is_some(),
        "ptt audio chunk",
    )?;
    send_json(
        socket,
        &json!({ "voiceActivity": { "type": "ACTIVITY_START" } }),
    )
    .await?;
    loop {
        let next = recv_json(socket, "ptt stream end").await?;
        if next.pointer("/realtimeInput/audioStreamEnd") == Some(&json!(true)) {
            break;
        }
        check(
            next.pointer("/realtimeInput/audio/data").is_some(),
            "ptt audio or stream end",
        )?;
    }
    send_json(
        socket,
        &json!({ "voiceActivity": { "type": "ACTIVITY_END" } }),
    )
    .await?;
    send_json(socket, &audio_reply(user, reply)).await
}

async fn run_push_to_talk(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let server = async {
        let mut s1 = accept_and_setup(&listener, Some(true)).await?;
        ptt_turn(&mut s1, "What is the capital of Sweden?", "Stockholm.").await?;
        expect_close(&mut s1).await?;

        let mut s2 = accept_and_setup(&listener, Some(true)).await?;
        ptt_turn(&mut s2, "What is the capital of Norway?", "Oslo.").await?;
        ptt_turn(&mut s2, "What is two plus two?", "Four.").await?;
        expect_close(&mut s2).await
    };

    let client = async {
        agent.talk_key_down();
        agent.send_audio(loud_pcm(3_200));
        let released_early = !agent.metrics().await.is_session_ready;
        agent.talk_key_up(false);
        let first = wait_notice(&mut notices, "cold ptt exchange", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.end("reset");
        let _ended = wait_notice(&mut notices, "cold ptt ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        check(
            released_early
                && matches!(first, AgentNotice::Exchange { assistant, .. } if assistant == "Stockholm."),
            "cold ptt assertions",
        )?;

        agent.talk_key_down();
        let _ready = wait_notice(&mut notices, "ptt ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent.send_audio(loud_pcm(3_200));
        agent.talk_key_up(false);
        let one = wait_notice(&mut notices, "ptt turn 1", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        check(agent.state().mic_closed, "ptt mic closed while key up")?;
        agent.send_audio(loud_pcm(3_200));
        agent.talk_key_down();
        agent.send_audio(loud_pcm(3_200));
        agent.talk_key_up(true);
        let two = wait_notice(&mut notices, "ptt turn 2", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.talk_key_down();
        agent.talk_key_up(false);
        let closed = wait_notice(&mut notices, "ptt tap close", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        let active = agent.metrics().await.is_active;
        agent.shutdown().await;
        check(
            matches!(one, AgentNotice::Exchange { assistant, .. } if assistant == "Oslo.")
                && matches!(two, AgentNotice::Exchange { assistant, .. } if assistant == "Four.")
                && closed == AgentNotice::Ended("you closed it".to_owned())
                && !active,
            "ptt full assertions",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("push-to-talk deadline"))??;
    Ok(())
}

async fn run_open_talk(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        for (user, reply) in [
            ("What is the capital of Norway?", "Oslo."),
            ("What is two plus two?", "Four."),
            ("And what is the capital of Sweden?", "Stockholm."),
        ] {
            let chunk = recv_json(&mut socket, "open-talk audio").await?;
            check(
                chunk.pointer("/realtimeInput/audio/data").is_some(),
                "open-talk audio payload",
            )?;
            send_json(&mut socket, &audio_reply(user, reply)).await?;
        }
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "open-talk ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent.send_audio(loud_pcm(3_200));
        let one = wait_notice(&mut notices, "open-talk turn 1", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.talk_key_down();
        agent.send_audio(loud_pcm(3_200));
        agent.talk_key_up(true);
        let two = wait_notice(&mut notices, "open-talk turn 2", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        let still_open = !agent.metrics().await.push_to_talk && !agent.state().mic_closed;
        agent.send_audio(loud_pcm(3_200));
        let three = wait_notice(&mut notices, "open-talk turn 3", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.talk_key_down();
        agent.talk_key_up(false);
        let closed = wait_notice(&mut notices, "open-talk tap close", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        let active = agent.metrics().await.is_active;
        agent.shutdown().await;
        check(
            still_open
                && matches!(one, AgentNotice::Exchange { assistant, .. } if assistant == "Oslo.")
                && matches!(two, AgentNotice::Exchange { assistant, .. } if assistant == "Four.")
                && matches!(three, AgentNotice::Exchange { assistant, .. } if assistant == "Stockholm.")
                && closed == AgentNotice::Ended("you closed it".to_owned())
                && !active,
            "open-talk assertions",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("open-talk deadline"))??;
    Ok(())
}
