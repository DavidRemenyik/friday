use std::fs::File;
use std::io::{Read as _, Seek as _, SeekFrom};
use std::path::Path;
use std::sync::OnceLock;

use regex::Regex;
use serde_json::Value;

use super::transcript::{message_body, strip_scaffolding};
use super::types::LiveProgress;

pub fn derive_step(text: &str) -> String {
    let Some(last) = text.lines().map(str::trim).rfind(|l| !l.is_empty()) else {
        return String::new();
    };
    if let Some(tool) = last.strip_prefix('[').and_then(|s| s.strip_suffix(']'))
        && !tool.is_empty()
    {
        return format!("Running {tool}…");
    }
    if last.chars().count() > 72 {
        let head: String = last.chars().take(71).collect();
        format!("{head}…")
    } else {
        last.to_owned()
    }
}

pub fn parse_progress_counts(text: &str) -> Option<(usize, usize, String)> {
    static OVERALL: OnceLock<Option<Regex>> = OnceLock::new();
    static NOW: OnceLock<Option<Regex>> = OnceLock::new();
    let re = OVERALL
        .get_or_init(|| Regex::new(r"Overall:\s*(\d+)/(\d+)\s*done").ok())
        .as_ref()?;
    let caps = re.captures(text)?;
    let done: usize = caps.get(1)?.as_str().parse().ok()?;
    let total: usize = caps.get(2)?.as_str().parse().ok()?;
    if total == 0 {
        return None;
    }
    let now = NOW
        .get_or_init(|| Regex::new(r"(?m)^Now:\s*(.+?)(?:\s*\([^)]+\))?\s*$").ok())
        .as_ref()
        .and_then(|r| r.captures(text))
        .and_then(|c| c.get(1))
        .map(|m| m.as_str().trim().to_owned())
        .unwrap_or_default();
    Some((done, total, now))
}

pub fn read_live_progress(path: &str) -> LiveProgress {
    let mut result = LiveProgress::default();
    if path.is_empty() {
        return result;
    }
    let Ok(mut file) = File::open(path) else {
        return result;
    };
    let file_size = file.metadata().map_or(0, |m| m.len());
    let tail_bytes: u64 = 64 * 1024;
    if file_size > tail_bytes && file.seek(SeekFrom::Start(file_size - tail_bytes)).is_err() {
        return result;
    }
    let mut bytes = Vec::new();
    if file.read_to_end(&mut bytes).is_err() {
        return result;
    }
    let text = String::from_utf8_lossy(&bytes);
    let mut lines: Vec<&str> = text.lines().filter(|l| !l.is_empty()).collect();
    if file_size > tail_bytes && !lines.is_empty() {
        lines.remove(0);
    }
    let mut found_todo = false;
    for raw in lines.into_iter().rev() {
        let Ok(obj) = serde_json::from_str::<Value>(raw) else {
            continue;
        };
        let msg = obj.get("message").unwrap_or(&obj);
        let role = msg.get("role").and_then(Value::as_str).unwrap_or("");
        if !found_todo {
            found_todo = apply_todo_from_entry(&obj, msg, role, &mut result);
        }
        if result.output.is_empty() && role == "assistant" {
            let body = message_body(msg, |part| {
                let kind = part.get("type").and_then(Value::as_str).unwrap_or("");
                if kind == "text" {
                    return part.get("text").and_then(Value::as_str).map(str::to_owned);
                }
                if matches!(kind, "tool_use" | "toolCall")
                    && let Some(name) = part.get("name").and_then(Value::as_str)
                {
                    let args = part.get("arguments").or_else(|| part.get("input"));
                    return Some(describe_tool_call(name, args));
                }
                None
            });
            let cleaned = strip_scaffolding(&body);
            if !cleaned.is_empty() {
                let chars: Vec<char> = cleaned.chars().collect();
                let start = chars.len().saturating_sub(2000);
                result.output = chars.get(start..).unwrap_or_default().iter().collect();
            }
        }
        if found_todo && !result.output.is_empty() {
            break;
        }
    }
    if result.step.is_empty() && !result.output.is_empty() {
        result.step = derive_step(&result.output);
    }
    result
}

fn apply_todo_from_entry(obj: &Value, msg: &Value, role: &str, result: &mut LiveProgress) -> bool {
    if let Some(output) = msg
        .get("output")
        .or_else(|| obj.get("output"))
        .and_then(Value::as_str)
        && let Some((done, total, now)) = parse_progress_counts(output)
    {
        result.apply(done, total, &now);
        return true;
    }
    let Some(parts) = msg.get("content").and_then(Value::as_array) else {
        return false;
    };
    for part in parts.iter().rev() {
        let kind = part.get("type").and_then(Value::as_str).unwrap_or("");
        let tool_text = if kind == "tool_result" {
            part.get("content").and_then(Value::as_str)
        } else if role == "toolResult" && kind == "text" {
            part.get("text").and_then(Value::as_str)
        } else {
            None
        };
        if let Some(tt) = tool_text
            && let Some((done, total, now)) = parse_progress_counts(tt)
        {
            result.apply(done, total, &now);
            return true;
        }
        if matches!(kind, "tool_use" | "toolCall")
            && part.get("name").and_then(Value::as_str) == Some("TodoWrite")
            && let Some(todos) = part
                .get("input")
                .or_else(|| part.get("arguments"))
                .and_then(|i| i.get("todos"))
                .and_then(Value::as_array)
            && !todos.is_empty()
        {
            let done = todos
                .iter()
                .filter(|t| t.get("status").and_then(Value::as_str) == Some("completed"))
                .count();
            let active = todos
                .iter()
                .find(|t| t.get("status").and_then(Value::as_str) == Some("in_progress"));
            let label = active
                .and_then(|t| t.get("activeForm").or_else(|| t.get("content")))
                .and_then(Value::as_str)
                .unwrap_or("");
            result.apply(done, todos.len(), label);
            return true;
        }
    }
    false
}

fn describe_tool_call(name: &str, args: Option<&Value>) -> String {
    if let Some(args) = args {
        for key in ["summary", "task_summary", "description"] {
            if let Some(text) = args.get(key).and_then(Value::as_str) {
                let trimmed = text.trim();
                if !trimmed.is_empty() {
                    return trimmed.to_owned();
                }
            }
        }
        if let Some(path) = args.get("path").and_then(Value::as_str) {
            let trimmed = path.trim();
            if !trimmed.is_empty() {
                let file = Path::new(trimmed)
                    .file_name()
                    .and_then(|n| n.to_str())
                    .unwrap_or(trimmed);
                return match name {
                    "read" => format!("Reading {file}"),
                    "edit" => format!("Editing {file}"),
                    "write" => format!("Writing {file}"),
                    _ => format!("{name} {file}"),
                };
            }
        }
        if let Some(cmd) = args.get("command").and_then(Value::as_str)
            && let Some(first) = cmd.lines().map(str::trim).find(|l| !l.is_empty())
        {
            return if first.chars().count() > 64 {
                let head: String = first.chars().take(63).collect();
                format!("{head}…")
            } else {
                first.to_owned()
            };
        }
    }
    format!("[{name}]")
}
