use std::collections::BTreeMap;
use std::path::Path;
use std::sync::{Arc, Mutex};

use serde_json::{Value, json};
use tokio::sync::watch;

use super::AgentBridge;
use super::selftest_harness::{SyncClient, read_line_async, send_sync, wait_prompts};
use super::types::{
    IslandPromptItem, PromptAnswer, PromptKind, PromptOption, PromptQuestion, PromptReplyMode,
    PromptSubmission,
};

pub(super) async fn verify_post_away_flows(
    bridge: &Arc<AgentBridge>,
    sock_path: &Path,
    tui: &Arc<Mutex<SyncClient>>,
    prompts_rx: &mut watch::Receiver<Vec<IslandPromptItem>>,
) -> bool {
    let b_ask = Arc::clone(bridge);
    let q_task = tokio::spawn(async move {
        b_ask
            .ask_question(
                vec![PromptQuestion {
                    id: "fq1".to_owned(),
                    header: "Color".to_owned(),
                    question: "Pick color?".to_owned(),
                    options: vec![PromptOption {
                        label: "Mint".to_owned(),
                        description: String::new(),
                    }],
                    multi_select: false,
                }],
                None,
            )
            .await
    });
    if !wait_prompts(prompts_rx, |p| {
        p.iter().any(|i| i.kind == PromptKind::FridayQuestion)
    })
    .await
    {
        println!("agent-bridge: ask_question did not surface");
        return false;
    }
    let fq_id = bridge
        .prompts()
        .into_iter()
        .find(|i| i.kind == PromptKind::FridayQuestion)
        .map(|i| i.id)
        .unwrap_or_default();
    let mut fq_ans = BTreeMap::new();
    fq_ans.insert(
        "fq1".to_owned(),
        PromptAnswer {
            selected: vec!["Mint".to_owned()],
            text: String::new(),
        },
    );
    bridge.handle_submission(PromptSubmission {
        item_id: fq_id,
        mode: PromptReplyMode::Direct,
        answers: fq_ans,
        text: String::new(),
    });
    let fq_res = q_task.await.ok();
    if fq_res
        .as_ref()
        .and_then(|v| v.get("status"))
        .and_then(Value::as_str)
        != Some("answered")
    {
        println!("agent-bridge: ask_question did not resolve");
        return false;
    }

    send_sync(
        tui,
        &json!({
            "type": "turn_finished", "event_id": "fin-terminal-resumed", "session_id": "tui-1",
            "last_user_message": "Check", "last_assistant_message": "Done."
        }),
    );
    if !wait_prompts(prompts_rx, |p| {
        p.iter().any(|i| i.id == "fin-terminal-resumed")
    })
    .await
    {
        println!("agent-bridge: fin-terminal-resumed did not appear");
        return false;
    }
    send_sync(
        tui,
        &json!({ "type": "session_update", "session_id": "tui-1", "state": "working" }),
    );
    if !wait_prompts(prompts_rx, |p| {
        !p.iter().any(|i| i.id == "fin-terminal-resumed")
    })
    .await
    {
        println!("agent-bridge: working state did not clear stale prompt");
        return false;
    }
    verify_replacement_and_tools(bridge, sock_path, tui, prompts_rx).await
}

async fn verify_replacement_and_tools(
    bridge: &Arc<AgentBridge>,
    sock_path: &Path,
    tui: &Arc<Mutex<SyncClient>>,
    prompts_rx: &mut watch::Receiver<Vec<IslandPromptItem>>,
) -> bool {
    let Some(tui2) = SyncClient::connect(sock_path).map(|c| Arc::new(Mutex::new(c))) else {
        println!("agent-bridge: failed to connect replacement tui");
        return false;
    };
    send_sync(
        &tui2,
        &json!({
            "type": "hello", "version": 1, "agent": "omo", "session_id": "tui-1",
            "title": "FRIDAY-2", "cwd": "/tmp/FRIDAY", "surface": "tui", "interactive": true, "pid": 1235
        }),
    );
    let ack2 = read_line_async(Arc::clone(&tui2)).await;
    if ack2
        .as_ref()
        .and_then(|v| v.get("accepted"))
        .and_then(Value::as_bool)
        != Some(true)
    {
        println!("agent-bridge: replacement tui rejected");
        return false;
    }
    send_sync(
        tui,
        &json!({
            "type": "turn_finished", "event_id": "fin-from-stale-fd", "session_id": "tui-1",
            "last_user_message": "Old", "last_assistant_message": "Stale."
        }),
    );
    send_sync(
        &tui2,
        &json!({
            "type": "question_opened", "request_id": "req-barrier", "session_id": "tui-1",
            "questions": [{ "id": "q1", "header": "B", "question": "Barrier?", "options": [{ "label": "Ok" }] }]
        }),
    );
    if !wait_prompts(prompts_rx, |p| p.iter().any(|i| i.id == "req-barrier")).await {
        println!("agent-bridge: barrier question did not appear");
        return false;
    }
    if bridge.prompts().iter().any(|i| i.id == "fin-from-stale-fd") {
        println!("agent-bridge: stale replaced connection injected a prompt");
        return false;
    }

    let ans_tool = bridge
        .run_tool(
            "agent_answer_question",
            &json!({ "request_id": "req-barrier", "selected": ["Ok"] }),
        )
        .await;
    let ans_wire = read_line_async(Arc::clone(&tui2)).await;
    if ans_tool
        .as_ref()
        .and_then(|v| v.get("answered"))
        .and_then(Value::as_bool)
        != Some(true)
        || ans_wire
            .as_ref()
            .and_then(|v| v.get("request_id"))
            .and_then(Value::as_str)
            != Some("req-barrier")
    {
        println!("agent-bridge: agent_answer_question tool failed");
        return false;
    }

    let send_tool = bridge
        .run_tool(
            "agent_send_prompt",
            &json!({ "session_id": "tui-1", "text": "Continue", "mode": "steer" }),
        )
        .await;
    let steer_wire = read_line_async(Arc::clone(&tui2)).await;
    if send_tool
        .as_ref()
        .and_then(|v| v.get("sent"))
        .and_then(Value::as_bool)
        != Some(true)
        || steer_wire
            .as_ref()
            .and_then(|v| v.get("mode"))
            .and_then(Value::as_str)
            != Some("steer")
    {
        println!("agent-bridge: agent_send_prompt tool failed");
        return false;
    }

    let stop_tool = bridge
        .run_tool("agent_stop", &json!({ "session_id": "tui-1" }))
        .await;
    if !stop_tool
        .as_ref()
        .and_then(|v| v.get("error"))
        .and_then(Value::as_str)
        .is_some_and(|e| e.contains("runs outside Friday Agents Chat"))
    {
        println!("agent-bridge: agent_stop did not refuse external session");
        return false;
    }
    true
}
