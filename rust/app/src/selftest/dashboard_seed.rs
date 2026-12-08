use std::collections::BTreeMap;
use std::fs;
use std::time::{SystemTime, UNIX_EPOCH};

use friday_core::capture::SnapshotRecord;
use friday_core::connections::{ConnectionPhase, ConnectionStatus, McpServer};
use friday_core::proactive::ProactiveSettings;
use serde_json::json;

use crate::dashboard::{DashboardState, PreviewConnections};

pub(crate) const ALL_PAGES: [&str; 13] = [
    "home",
    "voice",
    "appearance",
    "memory",
    "timeline",
    "reminders",
    "connections",
    "store",
    "agents",
    "privacy",
    "account",
    "updates",
    "help",
];

fn now_epoch() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}

pub(crate) fn seed_scratch_state(dash: &DashboardState) {
    if dash.memory.core().trim().is_empty() {
        dash.memory.set_core(
            "- Based in Bergen, Norway.\n- Prefers concise answers without filler.\n- Uses Zed for Rust and TypeScript work.",
        );
    }
    if dash.memory.recent(5).is_empty() {
        let _a = dash.memory.add(
            "preference",
            "Prefers hold-to-talk when other people are nearby.",
            None,
            false,
        );
        let _b = dash.memory.add(
            "fact",
            "Uses Google Chrome as the main browser with vertical tabs.",
            None,
            false,
        );
        let _c = dash.memory.add(
            "procedure",
            "Run cargo test --workspace before bundling Friday.",
            None,
            false,
        );
    }

    seed_activity(dash);
    seed_proactive_and_capture(dash);
    seed_connections(dash);
}

fn seed_activity(dash: &DashboardState) {
    let Some(store) = dash.activity_store.as_ref() else {
        return;
    };
    let now = now_epoch();
    let day_start = now - (now % 86_400.0);
    let samples = [
        (
            -4200.0,
            1800.0,
            "Zed",
            "TimelinePage.tsx — friday",
            "",
            "",
            "export function TimelinePage() { /* daily summaries and recent activity */ }",
        ),
        (
            -1900.0,
            1200.0,
            "Google Chrome",
            "GitHub — Friday PR #14",
            "https://github.com/friday/pull/14",
            "github.com",
            "Reviewing memory dashboard layout and MCP server tool names.",
        ),
        (
            -360.0,
            300.0,
            "Notes",
            "Launch checklist",
            "",
            "",
            "Confirm selftests pass and check every dashboard screenshot.",
        ),
    ];
    for (idx, (off, dur, app, title, url, domain, content)) in samples.iter().enumerate() {
        let end = (now + off).max(day_start + 60.0);
        let start = (end - dur).max(day_start);
        let fp = format!("seed-{idx}");
        let _ok = store.record(&SnapshotRecord {
            app,
            title,
            url,
            domain,
            content,
            focus_role: "",
            focus_name: "",
            fingerprint: &fp,
            at: end,
            since: Some(start),
            same_content: false,
        });
    }
    let _w = store.write(
        &format!(
            "INSERT OR REPLACE INTO chronicle(level,period_key,summary_text,snapshot_ids,is_dirty) VALUES('day',{day_start},?1,'1,2,3',0)"
        ),
        ["Built the Memory dashboard views in Zed, reviewed Friday PR #14 on GitHub, and updated the launch checklist in Notes."],
    );
}

fn seed_proactive_and_capture(dash: &DashboardState) {
    dash.proactive
        .set_handlers(std::sync::Arc::new(|_| {}), None, None);
    let p_settings = dash.proactive.settings();
    let _saved = dash.proactive.update_settings(ProactiveSettings {
        morning_brief: true,
        ..p_settings
    });
    let _nudged = dash.proactive.nudge(
        "Friday now remembers what you work on locally. Try asking \"what was I doing this morning?\"",
        now_epoch(),
    );

    let mut cap = dash.capture_settings();
    if cap.ignored.is_empty() {
        cap.ignored = vec!["Slack".to_owned(), "mail.google.com".to_owned()];
        let _saved = cap.save(&dash.home);
    }
}

fn seed_connections(dash: &DashboardState) {
    let servers = vec![
        McpServer {
            name: "filesystem".to_owned(),
            command: "npx".to_owned(),
            args: vec![
                "-y".to_owned(),
                "@modelcontextprotocol/server-filesystem".to_owned(),
                "~/Documents".to_owned(),
            ],
            env: BTreeMap::new(),
            enabled: true,
            skill_id: None,
        },
        McpServer {
            name: "github".to_owned(),
            command: "npx".to_owned(),
            args: vec![
                "-y".to_owned(),
                "@modelcontextprotocol/server-github".to_owned(),
            ],
            env: BTreeMap::new(),
            enabled: true,
            skill_id: None,
        },
        McpServer {
            name: "postgres".to_owned(),
            command: "/opt/homebrew/bin/mcp-postgres".to_owned(),
            args: vec!["--read-only".to_owned()],
            env: BTreeMap::new(),
            enabled: false,
            skill_id: None,
        },
    ];
    let mut statuses = BTreeMap::new();
    statuses.insert(
        "filesystem".to_owned(),
        ConnectionStatus {
            phase: ConnectionPhase::Ready,
            reason: None,
            tool_count: 11,
        },
    );
    statuses.insert(
        "github".to_owned(),
        ConnectionStatus {
            phase: ConnectionPhase::Connecting,
            reason: None,
            tool_count: 0,
        },
    );
    statuses.insert(
        "postgres".to_owned(),
        ConnectionStatus {
            phase: ConnectionPhase::Disabled,
            reason: None,
            tool_count: 0,
        },
    );
    dash.set_preview_connections(Some(PreviewConnections { servers, statuses }));

    let reg_path = dash.home.join("mcp-registration.json");
    if !reg_path.exists() {
        let sample = json!({
            "/home/friday": {
                "Claude Code (user)": { "path": "/home/friday/.claude.json" },
                "Codex": { "path": "/home/friday/.codex/config.toml" },
                ".agents/skills/friday/SKILL.md": { "path": "/home/friday/.agents/skills/friday/SKILL.md" }
            }
        });
        if let Ok(bytes) = serde_json::to_vec_pretty(&sample) {
            let _written = fs::write(&reg_path, bytes);
        }
    }
}
