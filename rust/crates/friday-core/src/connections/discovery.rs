use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::Path;

use serde_json::Value;

use super::store::McpServer;

#[derive(Debug, Default)]
pub(super) struct StoreState {
    pub(super) local: BTreeMap<String, McpServer>,
    pub(super) discovered: BTreeMap<String, McpServer>,
    pub(super) unsupported: BTreeSet<String>,
}

pub(super) fn discovery_paths() -> &'static [&'static str] {
    #[cfg(target_os = "macos")]
    {
        &[
            "Library/Application Support/Claude/claude_desktop_config.json",
            ".claude.json",
        ]
    }
    #[cfg(target_os = "windows")]
    {
        &[
            "AppData/Roaming/Claude/claude_desktop_config.json",
            ".claude.json",
        ]
    }
    #[cfg(all(not(target_os = "macos"), not(target_os = "windows")))]
    {
        &[".config/Claude/claude_desktop_config.json", ".claude.json"]
    }
}

pub(super) fn load_claude_config(path: &Path, state: &mut StoreState) {
    let Ok(bytes) = fs::read(path) else {
        return;
    };
    let Ok(root) = serde_json::from_slice::<Value>(&bytes) else {
        return;
    };
    let Some(entries) = root.get("mcpServers").and_then(Value::as_object) else {
        return;
    };
    for (name, entry) in entries {
        let command = entry
            .get("command")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned();
        let args = entry
            .get("args")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .filter_map(Value::as_str)
                    .map(str::to_owned)
                    .collect()
            })
            .unwrap_or_default();
        let env = entry
            .get("env")
            .and_then(Value::as_object)
            .map(|map| {
                map.iter()
                    .filter_map(|(k, v)| v.as_str().map(|s| (k.clone(), s.to_owned())))
                    .collect()
            })
            .unwrap_or_default();
        let disabled = entry
            .get("disabled")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let enabled_flag = entry
            .get("enabled")
            .and_then(Value::as_bool)
            .unwrap_or(true);
        let server = McpServer {
            name: name.clone(),
            command,
            args,
            env,
            enabled: !disabled && enabled_flag,
            skill_id: None,
        };
        if is_friday(&server) || is_goldfish(&server) {
            continue;
        }
        let transport = entry.get("type").and_then(Value::as_str).unwrap_or("");
        if entry.get("url").is_some() || matches!(transport, "http" | "sse" | "streamable-http") {
            state.unsupported.insert(name.clone());
        } else {
            state.unsupported.remove(name);
        }
        state.discovered.insert(name.clone(), server);
    }
}

pub(super) fn is_goldfish(server: &McpServer) -> bool {
    server.name.eq_ignore_ascii_case("goldfish")
        || Path::new(&server.command)
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.eq_ignore_ascii_case("goldfish-mcp"))
}

pub(super) fn is_friday(server: &McpServer) -> bool {
    server.name.eq_ignore_ascii_case("friday")
        || (Path::new(&server.command)
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| {
                n.eq_ignore_ascii_case("friday") || n.eq_ignore_ascii_case("friday.exe")
            })
            && server.args.iter().any(|arg| arg == "--mcp"))
}
