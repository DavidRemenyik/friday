use std::collections::BTreeMap;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::{Value, json};
use tokio::sync::watch;

use super::AgentBridge;
use super::selftest_harness::{
    SyncClient, TestIdle, TestPhone, TestSummarizer, read_line_async, send_sync, wait_prompts,
};
use super::types::{IslandPromptItem, PromptAnswer, PromptKind, PromptReplyMode, PromptSubmission};

pub(super) async fn verify_question_and_away(
    bridge: &Arc<AgentBridge>,
    tui: &Arc<Mutex<SyncClient>>,
    prompts_rx: &mut watch::Receiver<Vec<IslandPromptItem>>,
    idle: &Arc<TestIdle>,
    phone: &Arc<TestPhone>,
    summarizer: &Arc<TestSummarizer>,
) -> bool {
    if !verify_question_answer(bridge, tui, prompts_rx).await {
        return false;
    }
    send_sync(
        tui,
        &json!({
            "type": "question_opened", "request_id": "req-2", "session_id": "tui-1",
            "questions": [{ "id": "q1", "header": "Mode", "question": "Still there?", "options": [{ "label": "Yes" }] }]
        }),
    );
    if !wait_prompts(prompts_rx, |p| p.iter().any(|i| i.id == "req-2")).await
        || !phone
            .pushed
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .is_empty()
    {
        println!("agent-bridge: active question or phone suppression failed");
        return false;
    }
    idle.0.store(true, Ordering::Release);
    send_sync(
        tui,
        &json!({
            "type": "turn_finished", "event_id": "fin-1", "session_id": "tui-1",
            "session_prompt": "<ultrawork-mode>x</ultrawork-mode>Build the release",
            "last_user_message": "<system-reminder>y</system-reminder>Build it",
            "last_assistant_message": "All builds pass."
        }),
    );
    let phone_ready = tokio::time::timeout(Duration::from_secs(3), async {
        loop {
            let has_both = {
                let g = phone.pushed.lock().unwrap_or_else(PoisonError::into_inner);
                g.iter().any(|id| id == "fin-1") && g.iter().any(|id| id == "req-2")
            };
            let has_sum = summarizer
                .captured
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .is_some();
            if has_both && has_sum {
                return true;
            }
            tokio::select! {
                () = phone.notify.notified() => {}
                () = summarizer.notify.notified() => {}
            }
        }
    })
    .await
    .unwrap_or(false);
    if !phone_ready {
        println!("agent-bridge: locked away dispatch or summarizer did not complete");
        return false;
    }
    bridge.dismiss("req-2");
    let sum_ok = summarizer
        .captured
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .as_ref()
        .is_some_and(|(sp, lu, ast)| {
            sp == "Build the release" && lu == "Build it" && ast == "All builds pass."
        });
    if !sum_ok {
        println!("agent-bridge: summarizer did not receive cleaned prompts");
        return false;
    }
    bridge.handle_remote_reply(
        "fin-1",
        "direct",
        BTreeMap::new(),
        "Now run tests",
        Some("tui-1"),
    );
    let prompt_msg = read_line_async(Arc::clone(tui)).await;
    if prompt_msg
        .as_ref()
        .and_then(|v| v.get("type"))
        .and_then(Value::as_str)
        != Some("send_prompt")
        || prompt_msg
            .as_ref()
            .and_then(|v| v.get("text"))
            .and_then(Value::as_str)
            != Some("Now run tests")
    {
        println!("agent-bridge: bad send_prompt payload");
        return false;
    }
    true
}

async fn verify_question_answer(
    bridge: &Arc<AgentBridge>,
    tui: &Arc<Mutex<SyncClient>>,
    prompts_rx: &mut watch::Receiver<Vec<IslandPromptItem>>,
) -> bool {
    send_sync(
        tui,
        &json!({
            "type": "question_opened", "request_id": "req-1", "session_id": "tui-1",
            "questions": [{ "id": "q1", "header": "Mode", "question": "Pick a mode?", "options": [{ "label": "Fast" }, { "label": "Safe" }], "multi_select": false }]
        }),
    );
    if !wait_prompts(prompts_rx, |p| {
        p.first()
            .is_some_and(|i| i.id == "req-1" && i.kind == PromptKind::AgentQuestion)
    })
    .await
    {
        println!("agent-bridge: question did not appear");
        return false;
    }
    let mut answers = BTreeMap::new();
    answers.insert(
        "q1".to_owned(),
        PromptAnswer {
            selected: vec!["Safe".to_owned()],
            text: String::new(),
        },
    );
    bridge.handle_submission(PromptSubmission {
        item_id: "req-1".to_owned(),
        mode: PromptReplyMode::Direct,
        answers,
        text: String::new(),
    });
    let reply = read_line_async(Arc::clone(tui)).await;
    let reply_ok = reply
        .as_ref()
        .and_then(|v| v.get("type"))
        .and_then(Value::as_str)
        == Some("answer_question")
        && reply
            .as_ref()
            .and_then(|v| v.get("request_id"))
            .and_then(Value::as_str)
            == Some("req-1")
        && reply
            .as_ref()
            .and_then(|v| v.pointer("/answers/q1/selected/0"))
            .and_then(Value::as_str)
            == Some("Safe");
    if !reply_ok {
        println!("agent-bridge: bad answer_question payload");
        return false;
    }
    true
}
