use std::path::Path;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{Value, json};

use crate::home::FridayHome;
use crate::settings::Settings;

use super::format::fallback_summary;
use super::selftest_away::verify_question_and_away;
use super::selftest_flows::verify_post_away_flows;
use super::selftest_harness::{
    SyncClient, TestIdle, TestPhone, TestSummarizer, read_line_async, send_sync,
};
use super::transcript::{read_transcript_messages, strip_scaffolding};
use super::{AgentBridge, AgentBridgeConfig};

pub async fn agent_bridge_selftest(home: &FridayHome, settings: &Arc<Settings>) -> bool {
    if strip_scaffolding(
        "<ultrawork-mode>NOISE</ultrawork-mode><system-reminder>x</system-reminder>Ship build 266",
    ) != "Ship build 266"
    {
        println!("agent-bridge: stripScaffolding failed");
        return false;
    }
    let transcript_path = home.join("ab-transcript.jsonl");
    let turn_lines = [
        json!({ "type": "message", "message": { "role": "user", "content": [{ "type": "text", "text": "<system-reminder>x</system-reminder>Pick a lane" }] } }).to_string(),
        json!({ "type": "message", "message": { "role": "assistant", "content": [{ "type": "text", "text": "a".repeat(900) }] } }).to_string(),
        json!({ "type": "message", "message": { "role": "assistant", "content": [{ "type": "thinking", "thinking": "hm" }, { "type": "toolCall", "name": "ask_user_question", "arguments": { "questions": [{ "question": "Which lane?" }] } }] } }).to_string(),
    ];
    let pad_line = format!(
        r#"{{"type":"custom","customType":"work-custody","data":"{}"}}"#,
        "x".repeat(1000)
    );
    let mut all_lines = turn_lines.to_vec();
    all_lines.extend(std::iter::repeat_n(pad_line, 400));
    if tokio::fs::write(&transcript_path, all_lines.join("\n"))
        .await
        .is_err()
    {
        return false;
    }
    let turns = read_transcript_messages(&transcript_path.to_string_lossy(), 6);
    let turns_ok = turns.len() == 3
        && turns
            .first()
            .and_then(|v| v.get("text"))
            .and_then(Value::as_str)
            == Some("Pick a lane")
        && turns
            .get(1)
            .and_then(|v| v.get("text"))
            .and_then(Value::as_str)
            .map(|s| s.chars().count())
            == Some(500)
        && turns
            .get(2)
            .and_then(|v| v.get("text"))
            .and_then(Value::as_str)
            == Some("Asked: Which lane?");
    if !turns_ok {
        println!("agent-bridge: transcript turns not read back");
        return false;
    }
    let fb = fallback_summary(
        "Ask: deploy ios - wanted: build on TestFlight.\nFor you: Build 266 uploaded to TestFlight with Push enabled.\nNow: No task remains.\nNext: No task remains.",
        "iOS",
    );
    if fb != "Build 266 uploaded to TestFlight with Push enabled." {
        println!("agent-bridge: fallbackSummary mismatch: {fb}");
        return false;
    }

    let idle = Arc::new(TestIdle::default());
    let phone = Arc::new(TestPhone::default());
    let summarizer = Arc::new(TestSummarizer::default());
    let mut cfg = AgentBridgeConfig::new(home.clone(), Arc::clone(settings));
    cfg.idle = idle.clone();
    cfg.phone = Some(phone.clone());
    cfg.summarizer = Some(summarizer.clone());
    cfg.done_delay = Duration::ZERO;
    let bridge = Arc::new(AgentBridge::new(cfg));
    let sock_path = home.join("ab-test.sock");
    if bridge.start_at(&sock_path).is_err() {
        println!("agent-bridge: failed to start socket");
        return false;
    }
    let mut prompts_rx = bridge.subscribe_prompts();
    let Some(tui) = verify_handshake_and_tools(&bridge, &sock_path, &transcript_path).await else {
        bridge.stop();
        let _rm = tokio::fs::remove_file(&transcript_path).await;
        return false;
    };
    let mid_ok =
        verify_question_and_away(&bridge, &tui, &mut prompts_rx, &idle, &phone, &summarizer).await;
    idle.0.store(false, Ordering::Release);
    let ok = mid_ok && verify_post_away_flows(&bridge, &sock_path, &tui, &mut prompts_rx).await;
    bridge.stop();
    let _rm = tokio::fs::remove_file(&transcript_path).await;
    ok
}

async fn verify_handshake_and_tools(
    bridge: &Arc<AgentBridge>,
    sock_path: &Path,
    transcript_path: &Path,
) -> Option<Arc<Mutex<SyncClient>>> {
    let headless = SyncClient::connect(sock_path).map(|c| Arc::new(Mutex::new(c)))?;
    send_sync(
        &headless,
        &json!({
            "type": "hello", "version": 1, "agent": "omo", "session_id": "headless-1",
            "surface": "rpc", "interactive": false, "pid": 999
        }),
    );
    let ack = read_line_async(Arc::clone(&headless)).await;
    if ack
        .as_ref()
        .and_then(|v| v.get("accepted"))
        .and_then(Value::as_bool)
        != Some(false)
    {
        println!("agent-bridge: headless session was wrongly accepted");
        return None;
    }
    send_sync(
        &headless,
        &json!({
            "type": "question_opened", "request_id": "q-headless", "session_id": "headless-1",
            "questions": [{ "id": "q1", "header": "H", "question": "Should not appear?", "options": [{ "label": "No" }] }]
        }),
    );
    drop(headless);

    let tui = SyncClient::connect(sock_path).map(|c| Arc::new(Mutex::new(c)))?;
    send_sync(
        &tui,
        &json!({
            "type": "hello", "version": 1, "agent": "omo", "session_id": "tui-1",
            "title": "FRIDAY", "cwd": "/tmp/FRIDAY", "surface": "tui", "interactive": true, "pid": 1234,
            "transcript_path": transcript_path.to_string_lossy()
        }),
    );
    let tui_ack = read_line_async(Arc::clone(&tui)).await;
    if tui_ack
        .as_ref()
        .and_then(|v| v.get("accepted"))
        .and_then(Value::as_bool)
        != Some(true)
        || !bridge.prompts().is_empty()
    {
        println!("agent-bridge: tui handshake or headless isolation failed");
        return None;
    }
    let listed = bridge.run_tool("agent_list_sessions", &json!({})).await;
    let ctx_read = bridge
        .run_tool(
            "agent_read_context",
            &json!({ "session_id": "tui-1", "max_messages": 6 }),
        )
        .await;
    if listed
        .as_ref()
        .and_then(|v| v.pointer("/sessions/0/session_id"))
        .and_then(Value::as_str)
        != Some("tui-1")
        || ctx_read
            .as_ref()
            .and_then(|v| v.pointer("/messages/0/text"))
            .and_then(Value::as_str)
            != Some("Pick a lane")
    {
        println!(
            "agent-bridge: session list/context tools failed: listed={listed:?} ctx={ctx_read:?}"
        );
        return None;
    }
    Some(tui)
}
