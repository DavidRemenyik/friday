use std::io::{BufRead, BufReader, Write};
use std::process::{Command, Stdio};

use serde_json::{Value, json};

use crate::home::FridayHome;
use crate::memory::Memory;

use super::{McpServer, PROTOCOL_CURRENT, TOOLS, frame};

const CORE_FIXTURE: &str = "Friday MCP selftest fixture";

fn roundtrip_child(home: &FridayHome, requests: &[Value]) -> Result<(Vec<Value>, i32), String> {
    let exe = std::env::current_exe().map_err(|e| format!("current_exe failed: {e}"))?;
    let mut child = Command::new(&exe)
        .arg("--mcp")
        .env("FRIDAY_HOME", home.path())
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("spawn {} --mcp failed: {e}", exe.display()))?;

    let mut stdin = child
        .stdin
        .take()
        .ok_or_else(|| "mcp child stdin unavailable".to_owned())?;
    let stdout = child
        .stdout
        .take()
        .ok_or_else(|| "mcp child stdout unavailable".to_owned())?;

    for req in requests {
        let bytes = frame(req).map_err(|e| format!("frame error: {e}"))?;
        stdin
            .write_all(&bytes)
            .map_err(|e| format!("write to child failed: {e}"))?;
    }
    stdin
        .flush()
        .map_err(|e| format!("flush child stdin failed: {e}"))?;
    drop(stdin);

    let mut replies = Vec::new();
    for line in BufReader::new(stdout).lines() {
        let line = line.map_err(|e| format!("read child stdout failed: {e}"))?;
        if line.trim().is_empty() {
            continue;
        }
        let parsed: Value = serde_json::from_str(&line)
            .map_err(|e| format!("invalid JSON from child: {e} ({line})"))?;
        replies.push(parsed);
    }

    let status = child
        .wait()
        .map_err(|e| format!("wait child failed: {e}"))?;
    let code = status.code().unwrap_or(-1);
    Ok((replies, code))
}

fn roundtrip_in_process(
    home: &FridayHome,
    requests: &[Value],
) -> Result<(Vec<Value>, i32), String> {
    let mut input = Vec::new();
    for req in requests {
        let bytes = frame(req).map_err(|e| format!("frame error: {e}"))?;
        input.extend_from_slice(&bytes);
    }
    let mut output = Vec::new();
    let mut server = McpServer::new(home.clone());
    let code = server.run_stdio(BufReader::new(input.as_slice()), &mut output);
    let mut replies = Vec::new();
    for line in String::from_utf8_lossy(&output).lines() {
        if line.trim().is_empty() {
            continue;
        }
        let parsed: Value =
            serde_json::from_str(line).map_err(|e| format!("invalid JSON from server: {e}"))?;
        replies.push(parsed);
    }
    Ok((replies, code))
}

fn is_friday_binary() -> bool {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.file_stem().map(|s| s.to_string_lossy().to_lowercase()))
        .is_some_and(|stem| stem == "friday")
}

fn selftest_requests() -> Vec<Value> {
    vec![
        json!({ "jsonrpc": "2.0", "id": 1, "method": "server/discover" }),
        json!({
            "jsonrpc": "2.0",
            "id": 2,
            "method": "initialize",
            "params": { "protocolVersion": "2025-11-25" }
        }),
        json!({ "jsonrpc": "2.0", "method": "notifications/initialized" }),
        json!({ "jsonrpc": "2.0", "id": 3, "method": "tools/list" }),
        json!({
            "jsonrpc": "2.0",
            "id": 4,
            "method": "tools/call",
            "params": { "name": "friday_core_memory", "arguments": {} }
        }),
        json!({
            "jsonrpc": "2.0",
            "id": 5,
            "method": "tools/call",
            "params": {
                "name": "friday_remember",
                "arguments": { "text": "Kristian prefers dark roast coffee", "kind": "preference" }
            }
        }),
        json!({
            "jsonrpc": "2.0",
            "id": 6,
            "method": "tools/call",
            "params": {
                "name": "friday_recall",
                "arguments": { "query": "dark roast", "scope": "memory" }
            }
        }),
        json!({
            "jsonrpc": "2.0",
            "id": 7,
            "method": "tools/call",
            "params": { "name": "friday_chronicle", "arguments": { "period": "today" } }
        }),
        json!({
            "jsonrpc": "2.0",
            "id": 8,
            "method": "tools/call",
            "params": { "name": "unknown_tool", "arguments": {} }
        }),
    ]
}

fn verify_replies(replies: &[Value]) -> bool {
    let discover_ok = replies
        .first()
        .and_then(|r| r.pointer("/result/supportedVersions/0"))
        .and_then(Value::as_str)
        == Some(PROTOCOL_CURRENT);
    let init_ok = replies
        .get(1)
        .and_then(|r| r.pointer("/result/serverInfo/name"))
        .and_then(Value::as_str)
        == Some("friday");
    let listed_names: Vec<&str> = replies
        .get(2)
        .and_then(|r| r.pointer("/result/tools"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|t| t.get("name").and_then(Value::as_str))
                .collect()
        })
        .unwrap_or_default();
    let expected_names: Vec<&str> = TOOLS.iter().map(|t| t.name).collect();
    let tools_ok = listed_names == expected_names;
    let core_ok = replies
        .get(3)
        .and_then(|r| r.pointer("/result/content/0/text"))
        .and_then(Value::as_str)
        .is_some_and(|t| t.contains(CORE_FIXTURE));
    let remember_ok = replies
        .get(4)
        .and_then(|r| r.pointer("/result/content/0/text"))
        .and_then(Value::as_str)
        .is_some_and(|t| t.contains("\"stored\":true"));
    let recall_ok = replies
        .get(5)
        .and_then(|r| r.pointer("/result/content/0/text"))
        .and_then(Value::as_str)
        .is_some_and(|t| t.contains("dark roast"));
    let chronicle_ok = replies
        .get(6)
        .and_then(|r| r.pointer("/result/isError"))
        .is_none();
    let unknown_rejected = replies
        .get(7)
        .and_then(|r| r.pointer("/error/code"))
        .and_then(Value::as_i64)
        == Some(-32602);
    println!(
        "mcp: discover={discover_ok} init={init_ok} tools={tools_ok} core={core_ok} remember={remember_ok} recall={recall_ok} chronicle={chronicle_ok} unknown_rejected={unknown_rejected}"
    );
    discover_ok
        && init_ok
        && tools_ok
        && core_ok
        && remember_ok
        && recall_ok
        && chronicle_ok
        && unknown_rejected
}

pub async fn selftest(home: &FridayHome, _args: &[String]) -> bool {
    let memory = Memory::new(home.path());
    memory.set_core(CORE_FIXTURE);
    let requests = selftest_requests();
    let result = if is_friday_binary() {
        roundtrip_child(home, &requests)
    } else {
        roundtrip_in_process(home, &requests)
    };
    let (replies, code) = match result {
        Ok(pair) => pair,
        Err(err) => {
            eprintln!("mcp selftest: {err}");
            return false;
        }
    };
    if code != 0 || replies.len() != 8 {
        eprintln!(
            "mcp selftest: exit={code}, replies={} (expected 8)",
            replies.len()
        );
        return false;
    }
    verify_replies(&replies)
}
