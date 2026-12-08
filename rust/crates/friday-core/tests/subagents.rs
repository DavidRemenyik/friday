use std::collections::BTreeSet;
use std::error::Error;
use std::fs;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_core::agent::{ToolHandlerKind, ToolRegistry};
use friday_core::agent_bridge::types::SubagentBridgeHooks;
use friday_core::connections::ConnectedServices;
use friday_core::home::FridayHome;
use friday_core::plugins::{
    CoreHostConfig, CoreHostServices, HostServices, PluginBinding, dispatch_host_request,
};
use friday_core::settings::{Settings, parse_cli_overrides};
use friday_core::subagents::selftest_mock::MockDeskRunner;
use friday_core::subagents::{PluginTurnRunner, Stage, Subagents, project_context};
use serde_json::{Value, json};
use tempfile::tempdir;

type TestResult = Result<(), Box<dyn Error>>;

#[derive(Debug, Default)]
struct FakeTurnRunner {
    calls: Mutex<Vec<(String, Vec<String>, String)>>,
}

impl PluginTurnRunner for FakeTurnRunner {
    fn turn(&self, runner: &str, arguments: &[String], folder: &str) -> Value {
        self.calls
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push((runner.to_owned(), arguments.to_vec(), folder.to_owned()));
        json!({
            "turn": {
                "threadId": "cloud-thread-1",
                "status": "completed",
                "reply": "Added b.txt"
            }
        })
    }
}

fn scratch_home() -> Result<(tempfile::TempDir, FridayHome, Arc<Settings>), Box<dyn Error>> {
    let dir = tempdir()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    let settings = Arc::new(Settings::load(&home, parse_cli_overrides::<&str>(&[]))?);
    Ok((dir, home, settings))
}

#[test]
fn handoff_tools_are_implemented_in_registry() {
    for name in [
        "list_projects",
        "hand_off_task",
        "list_agent_threads",
        "open_agent_thread",
    ] {
        assert_eq!(
            ToolRegistry::lookup(name),
            Some(ToolHandlerKind::Implemented),
            "{name} should be Implemented"
        );
    }
}

#[test]
fn project_context_ranks_matching_docs_above_unrelated() -> TestResult {
    let dir = tempdir()?;
    let docs = dir.path().join("docs");
    fs::create_dir_all(&docs)?;
    fs::write(dir.path().join("AGENTS.md"), "Use cargo test.")?;
    fs::write(docs.join("scroll.md"), "How chat scroll works.")?;
    fs::write(docs.join("billing.md"), "Invoices and receipts.")?;

    let ctx = project_context(&dir.path().to_string_lossy(), "Fix the slow chat scroll");
    assert!(ctx.contains("AGENTS.md:"));
    assert!(ctx.contains("docs/scroll.md:"));
    assert!(!ctx.contains("docs/billing.md:"));
    Ok(())
}

#[tokio::test]
async fn unconfigured_agents_chat_returns_explicit_not_installed_error() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let missing_dev = dir.path().join("no-friday-chat");
    settings.set_agents_path(&missing_dev.to_string_lossy())?;
    let services = ConnectedServices::new(home, settings, None);
    let sa = services.subagents.as_ref().ok_or("missing subagents")?;
    if friday_core::subagents::FridayAgents::is_installed() {
        return Ok(());
    }

    let proj = services
        .dispatch_tool("list_projects", &json!({}))
        .await
        .ok_or("missing list_projects")?;
    assert!(
        proj.get("error")
            .and_then(Value::as_str)
            .unwrap_or("")
            .contains("Friday Agents Chat is not installed"),
        "expected not installed error, got {proj}"
    );

    let threads = services
        .dispatch_tool("list_agent_threads", &json!({ "kind": "" }))
        .await
        .ok_or("missing list_agent_threads")?;
    assert!(
        threads
            .get("error")
            .and_then(Value::as_str)
            .unwrap_or("")
            .contains("Friday Agents Chat is not installed"),
        "expected not installed error, got {threads}"
    );

    let opened = sa.open_agent_thread("unknown-id");
    assert!(opened.get("error").is_some());
    Ok(())
}

#[tokio::test]
async fn connected_services_dispatches_handoff_and_list_projects() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let project = dir.path().join("myproj");
    fs::create_dir_all(&project)?;
    let proj_str = project.to_string_lossy().into_owned();

    let services = ConnectedServices::new(home, settings, None);
    let sa = services.subagents.as_ref().ok_or("missing subagents")?;
    let mock = MockDeskRunner::new(proj_str.clone());
    mock.set_added(true);
    mock.set_state("ready_result");
    sa.set_desk(Some(mock.desk()));
    sa.set_timing(Duration::ZERO, Duration::ZERO);

    let listed = services
        .dispatch_tool("list_projects", &json!({}))
        .await
        .ok_or("missing list_projects")?;
    let first = listed
        .get("projects")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .ok_or("missing first project")?;
    assert_eq!(first.get("name").and_then(Value::as_str), Some("Picked"));
    assert_eq!(
        first.get("folder").and_then(Value::as_str),
        Some(proj_str.as_str())
    );

    let started = services
        .dispatch_tool(
            "hand_off_task",
            &json!({ "goal": "Add unit test", "folder": proj_str, "kind": "casual" }),
        )
        .await
        .ok_or("missing hand_off_task")?;
    assert_eq!(started.get("started").and_then(Value::as_bool), Some(true));
    sa.idle().await;

    assert!(sa.has_handoff_thread("t1"));
    assert_eq!(sa.list_subagents().len(), 1);
    let msgs = sa
        .read_subagent_messages("t1", 4)
        .await
        .ok_or("missing messages")?;
    assert!(
        msgs.iter()
            .any(|m| m.get("text").and_then(Value::as_str) == Some("READY"))
    );
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn plugin_host_services_routes_tasks_op_and_handoff() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let project = dir.path().join("repo");
    fs::create_dir_all(&project)?;
    let proj_str = project.to_string_lossy().into_owned();

    let subagents = Arc::new(Subagents::for_home(&home, settings));
    let turn_runner = Arc::new(FakeTurnRunner::default());
    subagents.set_turn_runner(Some(Arc::clone(&turn_runner) as Arc<dyn PluginTurnRunner>));
    subagents.set_timing(Duration::ZERO, Duration::ZERO);

    let host_services = Arc::new(
        CoreHostServices::new(CoreHostConfig {
            runtime: tokio::runtime::Handle::current(),
            screen: None,
            input: None,
            provider: None,
            account: None,
            settings: None,
            on_say: None,
            on_action_status: None,
            on_note: None,
        })
        .with_subagents(Arc::clone(&subagents)),
    );

    let mut cloud_uses = BTreeSet::new();
    cloud_uses.insert("tasks".to_owned());
    let cloud_binding = PluginBinding {
        extension_id: "cloud-handoff".to_owned(),
        uses: cloud_uses,
        lease: String::new(),
        services: Arc::clone(&host_services) as Arc<dyn HostServices>,
        speaker: Arc::new(std::sync::RwLock::new(None)),
    };
    let handoff_reply = tokio::task::spawn_blocking(move || {
        dispatch_host_request(
            &cloud_binding,
            &json!({
                "op": "handoff",
                "runner": "cloud-handoff",
                "goal": "Create b.txt",
                "folder": proj_str,
                "agent": ""
            }),
        )
    })
    .await?;
    assert_eq!(
        handoff_reply.get("started").and_then(Value::as_bool),
        Some(true)
    );
    subagents.idle().await;

    let mut agents_uses = BTreeSet::new();
    agents_uses.insert("tasks".to_owned());
    let agents_binding = PluginBinding {
        extension_id: "friday-agents".to_owned(),
        uses: agents_uses,
        lease: String::new(),
        services: host_services as Arc<dyn HostServices>,
        speaker: Arc::new(std::sync::RwLock::new(None)),
    };
    let tasks_reply = tokio::task::spawn_blocking(move || {
        dispatch_host_request(&agents_binding, &json!({ "op": "tasks" }))
    })
    .await?;
    let first_task = tasks_reply
        .get("tasks")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .ok_or("missing first task")?;
    assert_eq!(
        first_task.get("stage").and_then(Value::as_str),
        Some(Stage::Result.as_str())
    );
    assert!(
        first_task
            .get("summary")
            .and_then(Value::as_str)
            .unwrap_or("")
            .contains("Added b.txt")
    );
    let recorded = turn_runner
        .calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner);
    let first_call = recorded.first().ok_or("missing recorded call")?;
    assert_eq!(first_call.0, "cloud-handoff");
    assert!(first_call.1.contains(&"Create b.txt".to_owned()));
    Ok(())
}
