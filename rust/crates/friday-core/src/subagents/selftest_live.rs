use std::collections::BTreeMap;
use std::fs;
use std::sync::{Arc, PoisonError};
use std::time::Duration;

use serde_json::{Value, json};

use crate::agent_bridge::types::{PromptAnswer, PromptKind};
use crate::home::FridayHome;
use crate::settings::Settings;

use super::runner::Subagents;
use super::selftest_mock::{MockDeskRunner, RecordingObserver};
use super::types::{HandOffInput, ReplyInput, Stage};

pub(super) async fn check_answer_read_reply(
    subagents: &Arc<Subagents>,
    mock: &MockDeskRunner,
    observer: &Arc<RecordingObserver>,
    id: &str,
) -> bool {
    let tasks = subagents.serve(&json!({ "op": "tasks" })).await;
    let early = subagents
        .serve(&json!({ "op": "reply", "id": id, "text": "Go on" }))
        .await;
    if tasks.get("tasks").and_then(Value::as_array).map(Vec::len) != Some(1)
        || early.get("error").is_none()
    {
        eprintln!("subagents: serve tasks or early reply wrong: {tasks} | {early}");
        return false;
    }
    let mut answers = BTreeMap::new();
    answers.insert(
        "q1".to_owned(),
        PromptAnswer {
            selected: vec!["Cache".to_owned()],
            text: String::new(),
        },
    );
    subagents.reply(ReplyInput {
        id: id.to_owned(),
        answers,
        text: String::new(),
    });
    if subagents
        .head(id)
        .map(|h| (h.thinking, h.prompts.is_empty()))
        != Some((true, true))
    {
        eprintln!("subagents: head not busy while answering");
        return false;
    }
    subagents.idle().await;
    let answered_head = subagents.head(id);
    if !mock
        .calls()
        .contains("thread answer t1 --request req-1 --answers {\"q1\":\"Cache\"}")
        || answered_head
            .as_ref()
            .and_then(|h| h.prompts.first())
            .map(|p| (p.kind, p.summary.as_str()))
            != Some((
                PromptKind::AgentFinished,
                "S: Fixed the scroll. Tests pass.",
            ))
    {
        eprintln!("subagents: answer/result wrong: {answered_head:?}");
        return false;
    }
    let read_res = subagents.serve(&json!({ "op": "read", "id": id })).await;
    let read_ok = read_res
        .get("messages")
        .and_then(Value::as_array)
        .is_some_and(|msgs| {
            msgs.iter().any(|m| {
                m.get("text")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .contains("Fixed the scroll")
            })
        });
    let sent = subagents
        .serve(&json!({ "op": "reply", "id": id, "text": "Now check the iPhone" }))
        .await;
    subagents.idle().await;
    let problems = observer
        .problems
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone();
    if !read_ok
        || sent.get("sent").and_then(Value::as_bool) != Some(true)
        || !mock.calls().contains("thread send t1 Now check the iPhone")
        || subagents.jobs().first().map(|j| j.stage) != Some(Stage::Problem)
        || !problems
            .first()
            .is_some_and(|p| p.contains("failed: Provider is signed out."))
    {
        eprintln!("subagents: read/reply/problem wrong: {sent} | {problems:?}");
        return false;
    }
    true
}

pub async fn run_live(home: &FridayHome, settings: &Arc<Settings>, args: &[String]) -> bool {
    let folder = if let Some(path) = args.first().filter(|a| !a.starts_with('-')) {
        std::path::PathBuf::from(path)
    } else {
        let dir = home.path().join("subagents-live-project");
        if fs::create_dir_all(&dir).is_err() {
            eprintln!("subagents-live: failed to create scratch folder");
            return false;
        }
        dir
    };
    let folder_str = folder.to_string_lossy().into_owned();
    let subagents = Arc::new(Subagents::for_home(home, Arc::clone(settings)));
    let mock = MockDeskRunner::new(folder_str.clone());
    mock.set_added(true);
    mock.set_state("ready_result");
    subagents.set_desk(Some(mock.desk()));
    subagents.set_timing(Duration::ZERO, Duration::ZERO);

    let started = subagents
        .hand_off(HandOffInput {
            goal: "Reply with the single word READY. Do not read or change any file.".to_owned(),
            folder: folder_str.clone(),
            ..HandOffInput::default()
        })
        .await;
    subagents.idle().await;
    let jobs = subagents.jobs();
    let Some(job) = jobs.first() else {
        eprintln!("subagents-live: no job created: {started}");
        return false;
    };
    let Some(card) = subagents
        .head(&job.id)
        .and_then(|h| h.prompts.into_iter().next())
    else {
        eprintln!("subagents-live: no prompt card on head");
        return false;
    };
    println!(
        "subagents-live: thread={} stage={} summary={}",
        job.thread_id,
        job.stage.as_str(),
        card.summary
    );
    subagents.dismiss(&job.id);
    let _ = mock
        .desk()
        .cli(
            &[
                "project".to_owned(),
                "remove".to_owned(),
                "--force".to_owned(),
                folder_str,
            ],
            Duration::from_secs(15),
        )
        .await;
    job.stage == Stage::Result && card.summary.contains("READY")
}
