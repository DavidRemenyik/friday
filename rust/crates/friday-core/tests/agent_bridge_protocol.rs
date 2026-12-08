use std::collections::BTreeMap;
use std::error::Error;
use std::fs;
use std::io::{BufRead as _, BufReader, Write as _};
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use friday_core::agent_bridge::{AgentBridge, AgentBridgeConfig, read_live_progress};
use friday_core::{FridayHome, Settings};
use serde_json::json;
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn Error>>;

fn temp_home() -> Result<(TempDir, FridayHome, Arc<Settings>), Box<dyn Error>> {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    Ok((dir, home, settings))
}

#[cfg(unix)]
fn connect_local(
    path: &Path,
) -> Result<
    (
        BufReader<std::os::unix::net::UnixStream>,
        std::os::unix::net::UnixStream,
    ),
    Box<dyn Error>,
> {
    let stream = std::os::unix::net::UnixStream::connect(path)?;
    stream.set_read_timeout(Some(Duration::from_secs(3)))?;
    let writer = stream.try_clone()?;
    Ok((BufReader::new(stream), writer))
}

#[cfg(windows)]
fn connect_local(
    path: &Path,
) -> Result<(BufReader<uds_windows::UnixStream>, uds_windows::UnixStream), Box<dyn Error>> {
    let stream = uds_windows::UnixStream::connect(path)?;
    stream.set_read_timeout(Some(Duration::from_secs(3)))?;
    let writer = stream.try_clone()?;
    Ok((BufReader::new(stream), writer))
}

#[tokio::test(start_paused = true)]
async fn agent_bridge_debounces_turn_finished_and_routes_one_shot_messages() -> TestResult {
    let (_dir, home, settings) = temp_home()?;
    let mut cfg = AgentBridgeConfig::new(home.clone(), settings);
    cfg.done_delay = Duration::from_secs(1);
    let bridge = AgentBridge::new(cfg);
    let sock = home.join("debounce.sock");
    bridge.start_at(&sock)?;
    let mut prompts_rx = bridge.subscribe_prompts();
    let mut sessions_rx = bridge.subscribe_sessions();

    let (reader, mut writer) = connect_local(&sock)?;
    let reader = Arc::new(std::sync::Mutex::new(reader));
    writeln!(
        writer,
        "{}",
        json!({ "type": "hello", "version": 1, "agent": "omo", "session_id": "s1", "surface": "tui", "interactive": true })
    )?;
    writer.flush()?;
    let ack = read_line_blocking(Arc::clone(&reader)).await?;
    assert!(ack.contains("\"accepted\":true"));

    writeln!(
        writer,
        "{}",
        json!({ "type": "turn_finished", "event_id": "f-cancel", "session_id": "s1", "last_assistant_message": "Mid turn" })
    )?;
    writeln!(
        writer,
        "{}",
        json!({ "type": "session_update", "session_id": "s1", "state": "working" })
    )?;
    writer.flush()?;

    while sessions_rx.borrow().first().map(|s| s.state.as_str()) != Some("working") {
        sessions_rx.changed().await?;
    }
    tokio::time::advance(Duration::from_secs(2)).await;
    tokio::task::yield_now().await;
    assert!(
        bridge.prompts().is_empty(),
        "working state must cancel held turn_finished"
    );

    let (_r2, mut oneshot_writer) = connect_local(&sock)?;
    writeln!(
        oneshot_writer,
        "{}",
        json!({
            "type": "question_opened",
            "request_id": "q-oneshot",
            "session_id": "s1",
            "questions": [{ "id": "q1", "header": "OneShot", "question": "Confirm?", "options": [{ "label": "Yes" }] }]
        })
    )?;
    oneshot_writer.flush()?;
    while !prompts_rx.borrow().iter().any(|p| p.id == "q-oneshot") {
        prompts_rx.changed().await?;
    }
    let ans = bridge
        .run_tool(
            "agent_answer_question",
            &json!({ "request_id": "q-oneshot", "selected": ["Yes"] }),
        )
        .await
        .ok_or("no answer result")?;
    assert_eq!(ans.get("answered"), Some(&json!(true)));
    let wire = read_line_blocking(reader).await?;
    assert!(wire.contains("\"request_id\":\"q-oneshot\""));
    bridge.stop();
    Ok(())
}

async fn read_line_blocking<R: std::io::Read + Send + 'static>(
    reader: Arc<std::sync::Mutex<BufReader<R>>>,
) -> Result<String, Box<dyn Error>> {
    let line = tokio::task::spawn_blocking(move || -> std::io::Result<String> {
        let mut guard = reader
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let mut out = String::new();
        guard.read_line(&mut out)?;
        Ok(out)
    })
    .await??;
    Ok(line)
}

#[test]
fn read_live_progress_parses_todo_counts_and_tool_steps() -> TestResult {
    let dir = TempDir::new()?;
    let file = dir.path().join("live.jsonl");
    let lines = [
        json!({
            "message": {
                "role": "assistant",
                "content": [{ "type": "toolCall", "name": "edit", "arguments": { "path": "src/main.rs" } }]
            }
        })
        .to_string(),
        json!({
            "message": {
                "role": "toolResult",
                "content": [{ "type": "text", "text": "Now: Run checks (Verify)\nOverall: 3/5 done, 2 open." }]
            }
        })
        .to_string(),
    ];
    fs::write(&file, lines.join("\n"))?;
    let progress = read_live_progress(&file.to_string_lossy());
    assert_eq!(progress.total_steps, 5);
    assert_eq!(progress.step_index, 3);
    assert_eq!(progress.step, "Run checks");
    assert_eq!(progress.output, "Editing main.rs");
    Ok(())
}
