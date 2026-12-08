use std::error::Error;
use std::fs;
use std::io::BufReader;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use chrono::Local;
use friday_core::FridayHome;
use friday_core::mcp::{META_PREFIX, McpServer, PROTOCOL_CURRENT, frame, tool_schemas};
use rusqlite::Connection;
use serde_json::{Map, Value, json};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn Error>>;

fn temp_home() -> Result<(TempDir, FridayHome), Box<dyn Error>> {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    Ok((dir, home))
}

fn seed_activity_db(home: &FridayHome) -> TestResult {
    let conn = Connection::open(home.join("activity.sqlite"))?;
    conn.execute_batch(
        "CREATE TABLE snapshots(snapshot_id INTEGER PRIMARY KEY, content TEXT NOT NULL,
            app TEXT NOT NULL, window_title TEXT NOT NULL, url TEXT NOT NULL, domain TEXT NOT NULL,
            captured_at REAL NOT NULL, last_seen_at REAL NOT NULL, duration_s REAL NOT NULL DEFAULT 0,
            sighting_count INTEGER NOT NULL DEFAULT 1, fingerprint TEXT NOT NULL,
            focused_role TEXT NOT NULL DEFAULT '', focused_name TEXT NOT NULL DEFAULT '');
         CREATE VIRTUAL TABLE snapshots_fts USING fts5(content, app, window_title, url, domain,
            content='snapshots', content_rowid='snapshot_id');
         CREATE TRIGGER snapshot_insert AFTER INSERT ON snapshots BEGIN
            INSERT INTO snapshots_fts(rowid,content,app,window_title,url,domain)
            VALUES(new.snapshot_id,new.content,new.app,new.window_title,new.url,new.domain);
         END;
         CREATE TABLE chronicle(level TEXT, period_key REAL, summary_text TEXT NOT NULL,
            snapshot_ids TEXT NOT NULL, is_dirty INTEGER NOT NULL DEFAULT 0, UNIQUE(level,period_key));
         CREATE VIRTUAL TABLE chronicle_fts USING fts5(summary_text,content='chronicle');
         CREATE TRIGGER chronicle_insert AFTER INSERT ON chronicle BEGIN
            INSERT INTO chronicle_fts(rowid,summary_text) VALUES(new.rowid,new.summary_text);
         END;",
    )?;
    let now = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs_f64();
    conn.execute(
        "INSERT INTO snapshots(snapshot_id,content,app,window_title,url,domain,captured_at,last_seen_at,fingerprint)
         VALUES(7,'Debugging quantum widget pipeline in Zed','Zed','main.rs','','',?1,?1,'fp1')",
        [now - 60.0],
    )?;
    let mid_ts = Local::now()
        .date_naive()
        .and_hms_opt(0, 0, 0)
        .and_then(|dt| dt.and_local_timezone(Local).earliest())
        .ok_or("midnight timestamp")?
        .timestamp();
    #[expect(clippy::cast_precision_loss, reason = "Unix epoch fits in f64")]
    let today_mid = mid_ts as f64;
    conn.execute(
        "INSERT INTO chronicle(level,period_key,summary_text,snapshot_ids,is_dirty)
         VALUES('day',?1,'Worked on the quantum widget pipeline','7',0)",
        [today_mid],
    )?;
    Ok(())
}

fn parse_swift_mcp_tools(src: &str) -> Result<Vec<Value>, Box<dyn Error>> {
    let start = src
        .find("private static let tools = [")
        .ok_or("tools array missing in MCPServer.swift")?;
    let slice = src.get(start..).ok_or("slice")?;
    let mut out = Vec::new();
    let mut cursor = 0;
    while let Some(pos) = slice.get(cursor..).and_then(|s| s.find("Tool(")) {
        let begin = cursor + pos + 5;
        let rest = slice.get(begin..).ok_or("begin")?;
        let mut depth = 1usize;
        let mut in_str = false;
        let mut escaped = false;
        let mut end = begin;
        for (idx, ch) in rest.char_indices() {
            if in_str {
                if escaped {
                    escaped = false;
                } else if ch == '\\' {
                    escaped = true;
                } else if ch == '"' {
                    in_str = false;
                }
                continue;
            }
            match ch {
                '"' => in_str = true,
                '(' => depth += 1,
                ')' => {
                    depth -= 1;
                    if depth == 0 {
                        end = begin + idx;
                        break;
                    }
                }
                _ => {}
            }
        }
        let body = slice.get(begin..end).ok_or("body")?;
        let name = extract_named_string(body, "name:").ok_or("tool name")?;
        let description = extract_named_string(body, "description:").ok_or("tool desc")?;
        let fields = extract_string_dict(body, "fields:");
        let required = extract_string_list(body, "required:");
        let mut props = Map::new();
        for (k, v) in fields {
            props.insert(k, json!({ "type": "string", "description": v }));
        }
        out.push(json!({
            "name": name,
            "description": description,
            "inputSchema": {
                "type": "object",
                "properties": props,
                "required": required,
                "additionalProperties": false,
            }
        }));
        cursor = end + 1;
    }
    Ok(out)
}

fn parse_quoted(src: &str, start: usize) -> Option<(String, usize)> {
    let bytes = src.as_bytes();
    let mut i = start;
    while bytes.get(i).is_some_and(u8::is_ascii_whitespace) {
        i += 1;
    }
    if bytes.get(i) != Some(&b'"') {
        return None;
    }
    i += 1;
    let mut out = String::new();
    while i < bytes.len() {
        let ch = src.get(i..)?.chars().next()?;
        i += ch.len_utf8();
        if ch == '\\' {
            let esc = src.get(i..)?.chars().next()?;
            i += esc.len_utf8();
            out.push(esc);
        } else if ch == '"' {
            return Some((out, i));
        } else {
            out.push(ch);
        }
    }
    None
}

fn extract_named_string(body: &str, label: &str) -> Option<String> {
    let pos = body.find(label)?;
    parse_quoted(body, pos + label.len()).map(|(s, _)| s)
}

fn bracket_inner<'a>(body: &'a str, label: &str) -> Option<&'a str> {
    let pos = body.find(label)?;
    let rest = body.get(pos + label.len()..)?;
    let open = rest.find('[')?;
    let close = rest.get(open..)?.find(']')?;
    rest.get(open + 1..open + close)
}

fn extract_string_dict(body: &str, label: &str) -> Vec<(String, String)> {
    let Some(inner) = bracket_inner(body, label) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    let mut i = 0;
    while let Some((key, next)) = parse_quoted(inner, i) {
        let Some(colon) = inner.get(next..).and_then(|s| s.find(':')) else {
            break;
        };
        let Some((val, after)) = parse_quoted(inner, next + colon + 1) else {
            break;
        };
        out.push((key, val));
        i = after;
        if let Some(comma) = inner.get(i..).and_then(|s| s.find(',')) {
            i += comma + 1;
        } else {
            break;
        }
    }
    out
}

fn extract_string_list(body: &str, label: &str) -> Vec<String> {
    let Some(inner) = bracket_inner(body, label) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    let mut i = 0;
    while let Some((item, next)) = parse_quoted(inner, i) {
        out.push(item);
        i = next;
        if let Some(comma) = inner.get(i..).and_then(|s| s.find(',')) {
            i += comma + 1;
        } else {
            break;
        }
    }
    out
}

#[test]
fn mcp_tool_schemas_match_swift_mcp_server_exactly() -> TestResult {
    let swift_path =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../Sources/Friday/MCPServer.swift");
    let src = fs::read_to_string(&swift_path)?;
    let swift_tools = parse_swift_mcp_tools(&src)?;
    assert_eq!(swift_tools.len(), 5);
    assert_eq!(tool_schemas(), swift_tools);
    Ok(())
}

#[test]
fn mcp_stdio_handles_modern_and_legacy_protocol_and_all_five_tools() -> TestResult {
    let (_dir, home) = temp_home()?;
    seed_activity_db(&home)?;
    let mut server = McpServer::new(home);

    let parse_err = server.handle_line("{bad json").ok_or("parse err")?;
    assert_eq!(
        parse_err.pointer("/error/code").and_then(Value::as_i64),
        Some(-32700)
    );
    let uninit = server
        .handle_line(&json!({"jsonrpc":"2.0","id":1,"method":"tools/list"}).to_string())
        .ok_or("uninit")?;
    assert_eq!(
        uninit.pointer("/error/code").and_then(Value::as_i64),
        Some(-32600)
    );
    let unsupported = server
        .handle_line(
            &json!({
                "jsonrpc": "2.0", "id": 2, "method": "tools/list",
                "params": { "_meta": { format!("{META_PREFIX}protocolVersion"): "1999-01-01" } }
            })
            .to_string(),
        )
        .ok_or("unsupported")?;
    assert_eq!(
        unsupported.pointer("/error/code").and_then(Value::as_i64),
        Some(-32022)
    );
    let modern_list = server
        .handle_line(
            &json!({
                "jsonrpc": "2.0", "id": "m1", "method": "tools/list",
                "params": { "_meta": { format!("{META_PREFIX}protocolVersion"): PROTOCOL_CURRENT } }
            })
            .to_string(),
        )
        .ok_or("modern")?;
    assert_eq!(
        modern_list
            .pointer("/result/resultType")
            .and_then(Value::as_str),
        Some("complete")
    );
    assert!(
        server
            .handle_line(&json!({"jsonrpc":"2.0","method":"notifications/initialized"}).to_string())
            .is_none()
    );

    let lines = [
        json!({"jsonrpc":"2.0","id":10,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}),
        json!({"jsonrpc":"2.0","id":11,"method":"ping"}),
        json!({"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"friday_remember","arguments":{"text":"Likes espresso","kind":"core"}}}),
        json!({"jsonrpc":"2.0","id":13,"method":"tools/call","params":{"name":"friday_core_memory","arguments":{}}}),
        json!({"jsonrpc":"2.0","id":14,"method":"tools/call","params":{"name":"friday_recall","arguments":{"query":"quantum","scope":"all"}}}),
        json!({"jsonrpc":"2.0","id":15,"method":"tools/call","params":{"name":"friday_snapshots","arguments":{"ids":"7"}}}),
        json!({"jsonrpc":"2.0","id":16,"method":"tools/call","params":{"name":"friday_chronicle","arguments":{"period":"today"}}}),
        json!({"jsonrpc":"2.0","id":17,"method":"tools/call","params":{"name":"friday_chronicle","arguments":{"period":"not-a-date"}}}),
    ];
    let mut input = Vec::new();
    for line in &lines {
        input.extend_from_slice(&frame(line)?);
    }
    let mut output = Vec::new();
    assert_eq!(
        server.run_stdio(BufReader::new(input.as_slice()), &mut output),
        0
    );
    let replies: Vec<Value> = String::from_utf8(output)?
        .lines()
        .map(serde_json::from_str)
        .collect::<Result<_, _>>()?;
    assert_eq!(replies.len(), 8);
    let reply_text = |idx: usize| {
        replies
            .get(idx)
            .and_then(|r| r.pointer("/result/content/0/text"))
            .and_then(Value::as_str)
            .unwrap_or("")
    };
    assert!(reply_text(3).contains("Likes espresso"));
    assert!(reply_text(4).contains("quantum"));
    assert!(reply_text(5).contains("Debugging quantum widget"));
    assert!(reply_text(6).contains("quantum widget pipeline"));
    assert_eq!(
        replies
            .get(7)
            .and_then(|r| r.pointer("/result/isError"))
            .and_then(Value::as_bool),
        Some(true)
    );
    Ok(())
}
