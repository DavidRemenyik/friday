use std::fs;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, SystemTime};

use serde_json::Value;

use crate::agent_bridge::types::{IslandPromptItem, PromptKind};
use crate::home::FridayHome;
use crate::settings::Settings;

use super::runner::Subagents;
use super::selftest_extra::{ExtraCtx, check_reload_and_extra};
use super::selftest_live::check_answer_read_reply;
use super::selftest_mock::{FlagConsent, MockDeskRunner, RecordingObserver, ScriptedSummarizer};
use super::types::{HandOffInput, HeadObserver, Stage};

pub async fn run(home: &FridayHome, settings: &Arc<Settings>) -> bool {
    let scratch = home.path().join("subagents-selftest");
    let project = scratch.join("project");
    let picked = scratch.join("picked");
    if fs::create_dir_all(project.join("docs")).is_err()
        || fs::create_dir_all(&picked).is_err()
        || fs::write(project.join("AGENTS.md"), "Use bun.").is_err()
        || fs::write(project.join("docs/scroll.md"), "How chat scroll works.").is_err()
        || fs::write(project.join("docs/billing.md"), "Billing.").is_err()
    {
        eprintln!("subagents: failed to create scratch fixtures");
        return false;
    }

    let mock = MockDeskRunner::new(picked.to_string_lossy().into_owned());
    let file = scratch.join("subagents.json");
    let subagents = Arc::new(Subagents::new(file.clone(), Arc::clone(settings)));
    subagents.set_desk(Some(mock.desk()));
    subagents.set_timing(Duration::ZERO, Duration::ZERO);

    let shown_before = Arc::new(Mutex::new(Vec::new()));
    let sa_ref = Arc::clone(&subagents);
    subagents.set_summarizer(Some(Arc::new(ScriptedSummarizer {
        shown_before: Arc::clone(&shown_before),
        check_shown: Arc::new(move || {
            sa_ref
                .jobs()
                .iter()
                .any(|j| sa_ref.head(&j.id).is_some_and(|h| !h.prompts.is_empty()))
        }),
    })));
    let observer = Arc::new(RecordingObserver::default());
    subagents.set_observer(Some(Arc::clone(&observer) as Arc<dyn HeadObserver>));
    let allowed = Arc::new(AtomicBool::new(true));
    subagents.set_consent(Some(Arc::new(FlagConsent {
        allowed: Arc::clone(&allowed),
    })));
    subagents.start();

    let goal = "Fix the slow chat scroll";
    let project_str = project.to_string_lossy().into_owned();
    let picked_str = picked.to_string_lossy().into_owned();

    if !check_casual_and_validation(
        &subagents,
        &mock,
        &shown_before,
        &scratch,
        &project_str,
        goal,
    )
    .await
    {
        return false;
    }
    let Some(id) = check_start_and_question(&subagents, &mock, &project_str, goal).await else {
        return false;
    };
    if !check_answer_read_reply(&subagents, &mock, &observer, &id).await {
        return false;
    }

    let extra = ExtraCtx {
        scratch: &scratch,
        file: &file,
        id: &id,
        project_str: &project_str,
        picked_str: &picked_str,
        mock: &mock,
        settings,
        allowed: &allowed,
        shown_before: &shown_before,
    };
    if !check_reload_and_extra(&extra).await {
        return false;
    }
    subagents.dismiss(&id);
    if !subagents.jobs().is_empty() || subagents.head(&id).is_some() {
        eprintln!("subagents: dismiss left job behind");
        return false;
    }
    println!("subagents: all checks passed");
    true
}

async fn check_casual_and_validation(
    subagents: &Arc<Subagents>,
    mock: &MockDeskRunner,
    shown_before: &Arc<Mutex<Vec<bool>>>,
    scratch: &std::path::Path,
    project_str: &str,
    goal: &str,
) -> bool {
    let casual = subagents
        .hand_off(HandOffInput {
            goal: goal.to_owned(),
            folder: project_str.to_owned(),
            agent: "kiro".to_owned(),
            casual: true,
            ..HandOffInput::default()
        })
        .await;
    subagents.idle().await;
    let jobs = subagents.jobs();
    let calls = mock.calls();
    let Some(first) = jobs.first() else {
        eprintln!("subagents: casual hand-off created no job");
        return false;
    };
    if casual.get("started").and_then(Value::as_bool) != Some(true)
        || !calls.contains("--provider casual --model default")
        || !calls.contains(goal)
        || jobs.len() != 1
        || first.agent != "casual"
        || first.thread_id.is_empty()
    {
        eprintln!("subagents: casual hand-off failed: {casual} | {calls}");
        return false;
    }
    subagents.dismiss(&first.id);
    mock.clear_calls();
    mock.set_added(false);
    shown_before
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clear();

    let outside = IslandPromptItem {
        id: "req-9".to_owned(),
        kind: PromptKind::AgentQuestion,
        agent: "omo".to_owned(),
        session_id: "terminal-1".to_owned(),
        session_title: "Terminal".to_owned(),
        cwd: "/tmp".to_owned(),
        surface: "tui".to_owned(),
        preview: "Which branch?".to_owned(),
        summary: String::new(),
        questions: Vec::new(),
        created_at: SystemTime::now(),
    };
    subagents.mirror(vec![outside]);
    let mirrored_ok = subagents.head("session:terminal-1").is_some_and(|h| {
        h.prompts.len() == 1 && h.prompts.first().is_some_and(|p| p.id == "req-9")
    });
    subagents.mirror(Vec::new());
    if !mirrored_ok || subagents.head("session:terminal-1").is_some() {
        eprintln!("subagents: outside session head mirror failed");
        return false;
    }

    let unknown = subagents
        .hand_off(HandOffInput {
            goal: goal.to_owned(),
            folder: project_str.to_owned(),
            agent: "nope".to_owned(),
            ..HandOffInput::default()
        })
        .await;
    let missing = subagents
        .hand_off(HandOffInput {
            goal: goal.to_owned(),
            folder: scratch.join("none").to_string_lossy().into_owned(),
            ..HandOffInput::default()
        })
        .await;
    if !unknown
        .get("error")
        .and_then(Value::as_str)
        .unwrap_or("")
        .contains("casual, omo, pi")
        || mock.calls().contains("start")
        || missing.get("error").is_none()
    {
        eprintln!("subagents: unknown/missing validation failed: {unknown} | {missing}");
        return false;
    }
    true
}

async fn check_start_and_question(
    subagents: &Arc<Subagents>,
    mock: &MockDeskRunner,
    project_str: &str,
    goal: &str,
) -> Option<String> {
    mock.set_down(true);
    mock.clear_calls();
    let started = subagents
        .hand_off(HandOffInput {
            goal: goal.to_owned(),
            folder: project_str.to_owned(),
            ..HandOffInput::default()
        })
        .await;
    let first_after = subagents.jobs();
    if first_after.first().map(|j| j.thread_id.as_str()) != Some("t1")
        || first_after.first().map(|j| j.stage) != Some(Stage::Working)
        || mock.calls().contains("--wait")
    {
        eprintln!("subagents: thread_id not kept on start: {first_after:?}");
        return None;
    }
    subagents.idle().await;
    let after_start = mock.calls();
    let id = subagents.jobs().first()?.id.clone();
    let head = subagents.head(&id);
    let asked = head.as_ref().and_then(|h| h.prompts.first());
    let opts: Vec<&str> = asked
        .and_then(|p| p.questions.first())
        .map(|q| q.options.iter().map(|o| o.label.as_str()).collect())
        .unwrap_or_default();
    if started.get("started").and_then(Value::as_bool) != Some(true)
        || !after_start.contains("launch")
        || !after_start.contains(&format!("project add {project_str}"))
        || !after_start.contains("--provider omo --model default")
        || !after_start.contains("thread show t1")
        || asked.map(|p| p.kind) != Some(PromptKind::AgentQuestion)
        || opts != vec!["Visible only", "Cache"]
    {
        eprintln!("subagents: start/question card wrong: {started} | {after_start}");
        return None;
    }
    Some(id)
}
