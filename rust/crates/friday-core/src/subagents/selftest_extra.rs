use std::fs;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::Value;

use crate::settings::Settings;

use super::runner::Subagents;
use super::selftest_mock::{FlagConsent, MockDeskRunner, ScriptedSummarizer};
use super::types::{DropProject, HandOffInput, Job, Stage};

pub(super) struct ExtraCtx<'a> {
    pub(super) scratch: &'a Path,
    pub(super) file: &'a Path,
    pub(super) id: &'a str,
    pub(super) project_str: &'a str,
    pub(super) picked_str: &'a str,
    pub(super) mock: &'a MockDeskRunner,
    pub(super) settings: &'a Arc<Settings>,
    pub(super) allowed: &'a Arc<AtomicBool>,
    pub(super) shown_before: &'a Arc<Mutex<Vec<bool>>>,
}

pub(super) async fn check_reload_and_extra(ctx: &ExtraCtx<'_>) -> bool {
    let reloaded = Arc::new(Subagents::new(
        ctx.file.to_path_buf(),
        Arc::clone(ctx.settings),
    ));
    reloaded.start();
    if reloaded.jobs().first().map(|j| j.id.as_str()) != Some(ctx.id)
        || reloaded
            .head(ctx.id)
            .and_then(|h| h.prompts.first().map(|p| p.summary.clone()))
            .as_deref()
            != Some("S: Provider is signed out.")
    {
        eprintln!("subagents: reload failed");
        return false;
    }
    let Some(reattached) = check_reattach_and_reads(ctx).await else {
        return false;
    };
    check_projects_and_new_project(ctx, &reattached).await
}

async fn check_reattach_and_reads(ctx: &ExtraCtx<'_>) -> Option<Arc<Subagents>> {
    ctx.mock.set_state("answered");
    let running_file = ctx.scratch.join("running.json");
    let running_jobs = vec![
        sample_working_job("r-job-1", "Running", "t1", Some("r1"), ctx.project_str),
        sample_working_job("r-job-2", "Not started", "", None, ctx.project_str),
    ];
    if fs::write(
        &running_file,
        serde_json::to_vec(&running_jobs).unwrap_or_default(),
    )
    .is_err()
    {
        eprintln!("subagents: failed to write running.json");
        return None;
    }
    let reattached = Arc::new(Subagents::new(running_file, Arc::clone(ctx.settings)));
    reattached.set_desk(Some(ctx.mock.desk()));
    reattached.set_timing(Duration::ZERO, Duration::ZERO);
    let r_ref = Arc::clone(&reattached);
    reattached.set_summarizer(Some(Arc::new(ScriptedSummarizer {
        shown_before: Arc::new(Mutex::new(Vec::new())),
        check_shown: Arc::new(move || !r_ref.heads().is_empty()),
    })));
    reattached.start();
    reattached.idle().await;
    let rjobs = reattached.jobs();
    let (Some(first), Some(second)) = (rjobs.first(), rjobs.get(1)) else {
        eprintln!("subagents: reattach count wrong: {rjobs:?}");
        return None;
    };
    if first.stage != Stage::Result || second.stage != Stage::Problem {
        eprintln!("subagents: reattach stages wrong: {rjobs:?}");
        return None;
    }
    reattached.mark_read(&first.id);
    reattached.idle().await;
    if reattached.jobs().first().and_then(|j| j.read) != Some(true)
        || !ctx.mock.calls().contains("thread read t1")
    {
        eprintln!("subagents: mark_read failed");
        return None;
    }
    ctx.mock.set_state("unread");
    reattached.sync_reads().await;
    if reattached.jobs().first().and_then(|j| j.read) != Some(false) {
        eprintln!("subagents: sync_reads did not restore unread card");
        return None;
    }
    Some(reattached)
}

async fn check_projects_and_new_project(ctx: &ExtraCtx<'_>, reattached: &Arc<Subagents>) -> bool {
    let check_shown = ctx
        .shown_before
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone();
    if check_shown.len() != 2 || check_shown.contains(&false) {
        eprintln!("subagents: card waited for summary: {check_shown:?}");
        return false;
    }
    let listed = reattached.projects().await;
    let expected = vec![DropProject {
        title: "Picked".to_owned(),
        path: ctx.picked_str.to_owned(),
        icon_path: None,
        emoji: None,
        letters: Some("PI".to_owned()),
        color: Some("teal".to_owned()),
    }];
    if listed.ok().as_ref() != Some(&expected) {
        eprintln!("subagents: projects list wrong");
        return false;
    }
    ctx.mock.set_fail_project_list(true);
    let broken = reattached.projects().await;
    ctx.mock.set_fail_project_list(false);
    if !broken.is_err_and(|e| e.contains("Unknown subcommand")) {
        eprintln!("subagents: failing project list not reported");
        return false;
    }

    ctx.allowed.store(false, Ordering::Release);
    reattached.set_consent(Some(Arc::new(FlagConsent {
        allowed: Arc::clone(ctx.allowed),
    })));
    ctx.mock.clear_calls();
    reattached.direct(
        "From phone".to_owned(),
        true,
        Some(ctx.picked_str.to_owned()),
        true,
    );
    reattached.idle().await;
    if ctx.mock.calls().contains("thread start") {
        eprintln!("subagents: declined phone hand-off still started");
        return false;
    }

    reattached.set_projects_root(ctx.scratch.join("projects"));
    ctx.mock.clear_calls();
    let new_proj = reattached
        .hand_off(HandOffInput {
            goal: "Build garden".to_owned(),
            casual: true,
            new_project: "garden".to_owned(),
            ..HandOffInput::default()
        })
        .await;
    reattached.idle().await;
    let clash = reattached
        .hand_off(HandOffInput {
            goal: "Build garden".to_owned(),
            casual: true,
            new_project: "garden".to_owned(),
            ..HandOffInput::default()
        })
        .await;
    if new_proj.get("started").and_then(Value::as_bool) != Some(true)
        || !ctx.scratch.join("projects/garden/.git").exists()
        || clash.get("error").is_none()
    {
        eprintln!("subagents: new_project failed: {new_proj} | {clash}");
        return false;
    }
    true
}

fn sample_working_job(
    id: &str,
    title: &str,
    thread_id: &str,
    run_id: Option<&str>,
    folder: &str,
) -> Job {
    Job {
        id: id.to_owned(),
        title: title.to_owned(),
        agent: "Friday Agents".to_owned(),
        stage: Stage::Working,
        summary: String::new(),
        questions: Vec::new(),
        thread_id: thread_id.to_owned(),
        run_id: run_id.map(str::to_owned),
        request_id: String::new(),
        approval: false,
        goal: "Fix".to_owned(),
        folder: folder.to_owned(),
        last_ask: "Fix".to_owned(),
        runner: None,
        read: None,
    }
}
