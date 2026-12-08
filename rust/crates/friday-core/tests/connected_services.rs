use std::collections::BTreeMap;
use std::error::Error;
use std::fs;
use std::sync::{Arc, Mutex, PoisonError};

use friday_core::account::auth::{SystemClock, build_ordinary_http_client};
use friday_core::agent::{ToolHandlerKind, ToolRegistry};
use friday_core::agent_bridge::{AgentBridge, AgentBridgeConfig};
use friday_core::calendar::GoogleCalendar;
use friday_core::connections::{ConnectedServices, ConnectionsStore, McpServer, UserTurns};
use friday_core::github::GitHub;
use friday_core::secrets::Secrets;
use friday_core::{BrowserOpener, FridayHome, Settings};
use serde_json::{Value, json};
use tempfile::TempDir;
use url::Url;

type TestResult = Result<(), Box<dyn Error>>;

fn temp_home() -> Result<(TempDir, FridayHome, Arc<Settings>), Box<dyn Error>> {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    Ok((dir, home, settings))
}

#[derive(Debug, Default)]
struct RecordingBrowser(Mutex<Vec<Url>>);

impl BrowserOpener for RecordingBrowser {
    fn open_url(&self, url: &Url) -> Result<(), String> {
        self.0
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(url.clone());
        Ok(())
    }
}

#[test]
fn connected_service_tools_are_marked_implemented_in_registry() {
    let expected = [
        "calendar_event",
        "calendar_day",
        "calendar_find",
        "calendar_change",
        "calendar_delete",
        "calendar_connect",
        "github_inbox",
        "github_my_work",
        "github_search",
        "github_read",
        "github_comment",
        "github_connect",
        "ask_question",
        "agent_list_sessions",
        "agent_read_context",
        "agent_send_prompt",
        "agent_stop",
        "agent_answer_question",
    ];
    for name in expected {
        assert_eq!(
            ToolRegistry::lookup(name),
            Some(ToolHandlerKind::Implemented),
            "tool {name} should be Implemented"
        );
    }
}

#[tokio::test]
async fn disconnected_calendar_event_and_day_open_browser_and_github_reports_unconnected()
-> TestResult {
    let (_dir, home, settings) = temp_home()?;
    let browser = Arc::new(RecordingBrowser::default());
    let secrets = Arc::new(Secrets::for_home(&home, true));
    let turns = Arc::new(UserTurns::new());
    let store = Arc::new(ConnectionsStore::for_home(&home, None));
    let calendar = Arc::new(GoogleCalendar::new(
        Arc::clone(&secrets),
        Arc::clone(&turns),
        Some(browser.clone()),
    ));
    let github = Arc::new(GitHub::with_config(
        Arc::clone(&secrets),
        Arc::clone(&turns),
        Arc::new(SystemClock),
        browser.clone(),
        build_ordinary_http_client()?,
        "http://127.0.0.1:9".to_owned(),
        Arc::new(|| Box::pin(async { None })),
    ));
    let bridge = Arc::new(AgentBridge::new(AgentBridgeConfig::new(home, settings)));
    let services = ConnectedServices::with_parts(secrets, turns, store, calendar, github, bridge);

    let booked = services
        .dispatch_tool(
            "calendar_event",
            &json!({
                "title": "Team Lunch",
                "start": "2099-06-01T12:00",
                "account": "ada@example.com",
                "time_zone": "Europe/London"
            }),
        )
        .await
        .ok_or("calendar_event returned None")?;
    assert!(booked.get("error").is_none(), "unexpected error: {booked}");
    assert!(
        booked
            .get("route")
            .and_then(Value::as_str)
            .is_some_and(|r| r.contains("filled form is open"))
    );

    let day = services
        .dispatch_tool("calendar_day", &json!({}))
        .await
        .ok_or("calendar_day returned None")?;
    assert!(day.get("error").is_none(), "unexpected error: {day}");
    assert_eq!(
        day.get("last_event").and_then(Value::as_str),
        Some("Team Lunch")
    );
    {
        let opened = browser.0.lock().unwrap_or_else(PoisonError::into_inner);
        assert_eq!(opened.len(), 2);
        assert!(
            opened
                .first()
                .is_some_and(|u| u.as_str().contains("eventedit"))
        );
        assert!(
            opened
                .get(1)
                .is_some_and(|u| u.as_str().contains("/calendar/r/day/2099/6/1"))
        );
    }

    let gh = services
        .dispatch_tool("github_inbox", &json!({}))
        .await
        .ok_or("github_inbox returned None")?;
    assert!(
        gh.get("error")
            .and_then(Value::as_str)
            .is_some_and(|e| e.contains("GitHub isn't connected"))
    );

    let sessions = services
        .dispatch_tool("agent_list_sessions", &json!({}))
        .await
        .ok_or("agent_list_sessions returned None")?;
    assert_eq!(sessions.get("sessions"), Some(&json!([])));
    Ok(())
}

#[test]
fn connections_store_persists_owner_only_discovers_claude_and_filters_friday_and_goldfish()
-> TestResult {
    let (_dir, home, _settings) = temp_home()?;
    let fake_user_home = TempDir::new()?;
    let claude_json = fake_user_home.path().join(".claude.json");
    fs::write(
        &claude_json,
        json!({
            "mcpServers": {
                "friday": { "command": "/usr/local/bin/friday", "args": ["--mcp"] },
                "goldfish": { "command": "goldfish-mcp", "args": [] },
                "filesystem": { "command": "npx", "args": ["-y", "@mcp/fs"] },
                "remote-sse": { "type": "sse", "url": "https://example.com/sse" }
            }
        })
        .to_string(),
    )?;

    let store = ConnectionsStore::for_home(&home, Some(fake_user_home.path().to_path_buf()));
    store.reload()?;
    let names: Vec<String> = store.servers().into_iter().map(|s| s.name).collect();
    assert_eq!(
        names,
        vec!["filesystem".to_owned(), "remote-sse".to_owned()]
    );
    assert!(store.is_unsupported("remote-sse"));
    assert!(!store.is_unsupported("filesystem"));

    assert!(
        store
            .add(McpServer {
                name: "friday".to_owned(),
                command: "friday".to_owned(),
                args: vec!["--mcp".to_owned()],
                env: BTreeMap::new(),
                enabled: true,
                skill_id: None,
            })
            .is_err()
    );

    store.add(McpServer {
        name: "custom".to_owned(),
        command: "node".to_owned(),
        args: vec!["server.js".to_owned()],
        env: BTreeMap::new(),
        enabled: true,
        skill_id: None,
    })?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let mode = fs::metadata(store.file())?.permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
    }
    store.set_enabled("custom", false)?;
    assert_eq!(
        store
            .saved_servers()
            .into_iter()
            .find(|s| s.name == "custom")
            .map(|s| s.enabled),
        Some(false)
    );
    store.remove("custom")?;
    assert_eq!(store.saved_servers().len(), 0);
    Ok(())
}
