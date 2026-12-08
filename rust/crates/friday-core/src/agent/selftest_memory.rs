use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::time::timeout;

use crate::FridayHome;
use crate::memory::Memory;

use super::selftest_mock::{
    BOUND, MockError, accept_and_setup, audio_reply, check, expect_close, recv_json, send_json,
    spawn_live_agent, wait_notice,
};
use super::types::AgentNotice;

pub(super) async fn run_memory_write(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        let prompt = recv_json(&mut socket, "memory-write prompt").await?;
        check(
            prompt
                .pointer("/realtimeInput/text")
                .and_then(Value::as_str)
                .is_some_and(|s| s.contains("Zed")),
            "memory-write prompt text",
        )?;
        send_json(
            &mut socket,
            &json!({
                "toolCall": {
                    "functionCalls": [{
                        "id": "mem-w-1",
                        "name": "remember",
                        "args": {
                            "kind": "fact",
                            "text": "Favourite code editor is Zed and lives in Bergen."
                        }
                    }]
                }
            }),
        )
        .await?;
        let resp = recv_json(&mut socket, "remember response").await?;
        let status = resp
            .pointer("/toolResponse/functionResponses/0/response/status")
            .and_then(Value::as_str);
        let stored = resp
            .pointer("/toolResponse/functionResponses/0/response/stored")
            .and_then(Value::as_bool);
        check(
            status == Some("ok") && stored == Some(true),
            "remember stored",
        )?;
        send_json(
            &mut socket,
            &audio_reply(
                "Please remember that my favourite code editor is Zed and that I live in Bergen.",
                "Got it, I will remember Zed and Bergen.",
            ),
        )
        .await?;
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "memory-write ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent
            .say("Please remember that my favourite code editor is Zed and that I live in Bergen.");
        let _ex = wait_notice(&mut notices, "memory-write exchange", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.end("done");
        let _ended = wait_notice(&mut notices, "memory-write ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        agent.settle().await;
        agent.shutdown().await;
        let stored = Memory::new(home.path()).recent(20);
        check(
            stored.iter().any(|item| item.text.contains("Zed")),
            "memory-write persisted Zed",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("memory-write deadline"))??;
    Ok(())
}

pub(super) async fn run_memory_read(home: &FridayHome) -> Result<(), MockError> {
    let seed = Memory::new(home.path());
    check(
        seed.add("fact", "My favourite code editor is Zed.", None, false),
        "memory-read seed",
    )?;
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        let _prompt = recv_json(&mut socket, "memory-read prompt").await?;
        send_json(
            &mut socket,
            &json!({
                "toolCall": {
                    "functionCalls": [{
                        "id": "mem-r-1",
                        "name": "recall",
                        "args": { "query": "favourite code editor", "scope": "all" }
                    }]
                }
            }),
        )
        .await?;
        let resp = loop {
            let msg = recv_json(&mut socket, "recall response").await?;
            if msg
                .pointer("/toolResponse/functionResponses/0/response")
                .is_some()
            {
                break msg;
            }
        };
        let found_zed = resp.to_string().to_lowercase().contains("zed");
        let reply = if found_zed {
            "Your favourite code editor is Zed."
        } else {
            "I do not have that saved."
        };
        send_json(
            &mut socket,
            &audio_reply("What is my favourite code editor?", reply),
        )
        .await?;
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "memory-read ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent.say("What is my favourite code editor? Answer in one short sentence.");
        let ex = wait_notice(&mut notices, "memory-read exchange", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.end("done");
        let _ended = wait_notice(&mut notices, "memory-read ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        agent.shutdown().await;
        check(
            matches!(ex, AgentNotice::Exchange { assistant, .. } if assistant.to_lowercase().contains("zed")),
            "memory-read replied zed",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("memory-read deadline"))??;
    Ok(())
}
