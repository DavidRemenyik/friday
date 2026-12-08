use std::fs;
use std::sync::Arc;
use std::time::SystemTime;

use crate::agent_bridge::progress::read_live_progress;
use crate::agent_bridge::types::{
    ConnectedSession, IslandPromptItem, PromptKind, PromptOption, PromptQuestion,
};
use crate::home::FridayHome;
use crate::settings::Settings;

use super::runner::Subagents;
use super::types::{Job, Stage};

pub async fn run(home: &FridayHome, settings: &Arc<Settings>) -> bool {
    let scratch = home.path().join("subagents-zoo");
    let transcript = scratch.join("session.jsonl");
    let eval_only = scratch.join("eval-only.jsonl");
    let jsonl = concat!(
        r#"{"role":"user","content":"Check tests"}"#,
        "\n",
        r#"{"type":"message","message":{"role":"toolResult","toolName":"todo","content":[{"type":"text","text":"Now: Run integration checks (Verify)\nOverall: 2/4 done, 2 open."}]}}"#,
        "\n",
        r#"{"type":"message","message":{"role":"assistant","content":[{"type":"toolCall","name":"eval","arguments":{"summary":"Running cargo test on subagents"}},{"type":"text","text":"12/12 checks green so far"}]}}"#,
        "\n",
    );
    let eval_jsonl = r#"{"type":"message","message":{"role":"assistant","content":[{"type":"toolCall","name":"eval","arguments":{"summary":"Checking git diff and staging hunks"}}]}}"#;
    if fs::create_dir_all(&scratch).is_err()
        || fs::write(&transcript, jsonl).is_err()
        || fs::write(&eval_only, eval_jsonl).is_err()
    {
        eprintln!("subagents-zoo: failed to write transcript fixtures");
        return false;
    }
    if read_live_progress(&eval_only.to_string_lossy()).step
        != "Checking git diff and staging hunks"
    {
        eprintln!("subagents-zoo: eval summary not extracted");
        return false;
    }

    let subagents = Arc::new(Subagents::new(
        scratch.join("subagents.json"),
        Arc::clone(settings),
    ));
    if !check_grouping(&subagents, &transcript.to_string_lossy()).await {
        return false;
    }
    if !check_detach_and_mirror(&subagents) {
        return false;
    }
    println!("subagents-zoo: grouped=3 detached=1 mirrored=ok");
    true
}

async fn check_grouping(subagents: &Arc<Subagents>, transcript_path: &str) -> bool {
    let j1 = working_job("j-1", "Fix scroll perf", "omo", "t-101");
    let j2 = working_job("j-2", "Audit auth flow", "pi", "");
    {
        let mut st = subagents.lock();
        st.jobs.push(j1);
        st.jobs.push(j2);
    }
    subagents.refresh_head("j-1");
    subagents.refresh_head("j-2");
    subagents.update_live_output(
        "j-1",
        "Profiling ScrollView layout pass...\nFrame time dropped from 18ms to 4ms",
    );
    let outside = ConnectedSession {
        conn_id: 99,
        agent: "omo".to_owned(),
        session_id: "ext-term-1".to_owned(),
        title: "Terminal QA".to_owned(),
        cwd: "/".to_owned(),
        surface: "tui".to_owned(),
        pid: 42,
        tty: String::new(),
        pane_id: String::new(),
        transcript_path: transcript_path.to_owned(),
        state: "working".to_owned(),
        latest_output: String::new(),
        step: String::new(),
        step_index: 0,
        total_steps: 0,
        progress: None,
        capabilities: vec!["prompt".to_owned(), "question".to_owned()],
        thread_id: String::new(),
    };
    subagents.sync_working_sessions(vec![outside]);
    subagents.poll_live_outputs().await;

    let running = subagents.running_agents();
    let j1_ok = running.iter().find(|r| r.id == "j-1").is_some_and(|e| {
        e.latest_output.contains("Frame time dropped") && e.step.contains("Frame time dropped")
    });
    let ext_ok = running
        .iter()
        .find(|r| r.id == "ext-term-1")
        .is_some_and(|e| {
            e.latest_output.contains("12/12 checks green")
                && e.total_steps == 4
                && e.step == "Run integration checks"
                && e.progress.is_some_and(|p| (p - 0.5).abs() < 1e-6)
        });
    if running.len() != 3 || !j1_ok || !ext_ok {
        eprintln!("subagents-zoo: grouping or live progress failed: {running:?}");
        return false;
    }
    true
}

fn check_detach_and_mirror(subagents: &Arc<Subagents>) -> bool {
    {
        let mut st = subagents.lock();
        if let Some(job) = st.jobs.iter_mut().find(|j| j.id == "j-1") {
            job.stage = Stage::Result;
            "Scroll fixed.".clone_into(&mut job.summary);
        }
    }
    subagents.refresh_head("j-1");
    subagents.sync_zoo();
    let after_finish = subagents.running_agents();
    let detached_prompt = subagents
        .head("j-1")
        .and_then(|h| h.prompts.into_iter().next());
    if after_finish.len() != 2
        || after_finish.iter().any(|r| r.id == "j-1")
        || detached_prompt.as_ref().map(|p| p.kind) != Some(PromptKind::AgentFinished)
    {
        eprintln!("subagents-zoo: detach on finish failed");
        return false;
    }

    let outside_q = IslandPromptItem {
        id: "req-ext-q".to_owned(),
        kind: PromptKind::AgentQuestion,
        agent: "omo".to_owned(),
        session_id: "ext-term-1".to_owned(),
        session_title: "Terminal QA".to_owned(),
        cwd: "/".to_owned(),
        surface: "tui".to_owned(),
        preview: "Pick one?".to_owned(),
        summary: String::new(),
        questions: vec![PromptQuestion {
            id: "q1".to_owned(),
            header: "Choice".to_owned(),
            question: "Pick one?".to_owned(),
            options: vec![PromptOption {
                label: "A".to_owned(),
                description: String::new(),
            }],
            multi_select: false,
        }],
        created_at: SystemTime::now(),
    };
    subagents.mirror(vec![outside_q]);
    if subagents
        .running_agents()
        .iter()
        .any(|r| r.id == "ext-term-1")
    {
        eprintln!("subagents-zoo: session with open question stayed in zoo");
        return false;
    }
    subagents.mirror(Vec::new());
    if !subagents
        .running_agents()
        .iter()
        .any(|r| r.id == "ext-term-1")
    {
        eprintln!("subagents-zoo: session did not return to zoo after question resolved");
        return false;
    }

    subagents.sync_working_sessions(Vec::new());
    let outside_fin = IslandPromptItem {
        id: "req-ext-fin".to_owned(),
        kind: PromptKind::AgentFinished,
        agent: "omo".to_owned(),
        session_id: "ext-term-1".to_owned(),
        session_title: "Terminal QA".to_owned(),
        cwd: "/".to_owned(),
        surface: "tui".to_owned(),
        preview: "Done.".to_owned(),
        summary: "All checks green.".to_owned(),
        questions: Vec::new(),
        created_at: SystemTime::now(),
    };
    subagents.mirror(vec![outside_fin]);
    let ext_head_ok = subagents
        .head("session:ext-term-1")
        .is_some_and(|h| h.prompts.len() == 1);
    subagents.mirror(Vec::new());
    if !ext_head_ok || subagents.head("session:ext-term-1").is_some() {
        eprintln!("subagents-zoo: outside finished session head failed");
        return false;
    }
    true
}

fn working_job(id: &str, title: &str, agent: &str, thread_id: &str) -> Job {
    Job {
        id: id.to_owned(),
        title: title.to_owned(),
        agent: agent.to_owned(),
        stage: Stage::Working,
        summary: String::new(),
        questions: Vec::new(),
        thread_id: thread_id.to_owned(),
        run_id: None,
        request_id: String::new(),
        approval: false,
        goal: title.to_owned(),
        folder: "/".to_owned(),
        last_ask: title.to_owned(),
        runner: None,
        read: None,
    }
}
