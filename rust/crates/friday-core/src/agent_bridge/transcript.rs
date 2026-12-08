use std::fs::File;
use std::io::{Read as _, Seek as _, SeekFrom};
use std::sync::OnceLock;

use regex::Regex;
use serde_json::{Value, json};

pub fn strip_scaffolding(text: &str) -> String {
    static PATTERNS: OnceLock<Vec<Regex>> = OnceLock::new();
    static MULTI_NL: OnceLock<Option<Regex>> = OnceLock::new();
    let patterns = PATTERNS.get_or_init(|| {
        [
            r"(?is)<ultrawork-mode>.*?</ultrawork-mode>",
            r"(?is)<system-reminder>.*?</system-reminder>",
            r"(?is)<recalled-memory[^>]*>.*?</recalled-memory>",
            r"(?is)<environment_context>.*?</environment_context>",
            r"(?is)\[Restored context after compaction.*$",
        ]
        .into_iter()
        .filter_map(|p| Regex::new(p).ok())
        .collect()
    });
    let mut s = text.to_owned();
    for re in patterns {
        s = re.replace_all(&s, "").into_owned();
    }
    if let Some(re) = MULTI_NL.get_or_init(|| Regex::new(r"\n{3,}").ok()) {
        s = re.replace_all(&s, "\n\n").into_owned();
    }
    s.trim().to_owned()
}

pub fn read_first_user_prompt(path: &str) -> String {
    if path.is_empty() {
        return String::new();
    }
    let Ok(mut file) = File::open(path) else {
        return String::new();
    };
    let mut buf = vec![0u8; 32_768];
    let Ok(n) = file.read(&mut buf) else {
        return String::new();
    };
    let text = String::from_utf8_lossy(buf.get(..n).unwrap_or_default());
    for raw in text.lines() {
        if raw.trim().is_empty() {
            continue;
        }
        let Ok(obj) = serde_json::from_str::<Value>(raw) else {
            continue;
        };
        let msg = obj.get("message").unwrap_or(&obj);
        if msg.get("role").and_then(Value::as_str) != Some("user") {
            continue;
        }
        let body = message_body(msg, |part| {
            (part.get("type").and_then(Value::as_str) == Some("text"))
                .then(|| part.get("text").and_then(Value::as_str).map(str::to_owned))
                .flatten()
        });
        let cleaned = strip_scaffolding(&body);
        if !cleaned.is_empty() {
            return cleaned.chars().take(1200).collect();
        }
    }
    String::new()
}

pub fn read_transcript_messages(path: &str, limit: usize) -> Vec<Value> {
    if path.is_empty() {
        return Vec::new();
    }
    let Ok(mut file) = File::open(path) else {
        return Vec::new();
    };
    let file_size = file.metadata().map_or(0, |m| m.len());
    let mut tail_bytes: u64 = 256 * 1024;
    loop {
        let partial = file_size > tail_bytes;
        let offset = if partial {
            file_size.saturating_sub(tail_bytes)
        } else {
            0
        };
        if file.seek(SeekFrom::Start(offset)).is_err() {
            return Vec::new();
        }
        let mut raw_bytes = Vec::new();
        if file.read_to_end(&mut raw_bytes).is_err() {
            return Vec::new();
        }
        let text = String::from_utf8_lossy(&raw_bytes);
        let mut lines: Vec<&str> = text.lines().filter(|l| !l.is_empty()).collect();
        if partial && !lines.is_empty() {
            lines.remove(0);
        }
        let turns: Vec<Value> = lines.into_iter().filter_map(transcript_turn).collect();
        if turns.len() >= limit || !partial || tail_bytes >= 16 * 1024 * 1024 {
            let skip = turns.len().saturating_sub(limit);
            return turns.into_iter().skip(skip).collect();
        }
        tail_bytes = tail_bytes.saturating_mul(4);
    }
}

fn transcript_turn(raw: &str) -> Option<Value> {
    let obj: Value = serde_json::from_str(raw).ok()?;
    let msg = obj.get("message").unwrap_or(&obj);
    let role = msg.get("role").and_then(Value::as_str)?;
    if role != "user" && role != "assistant" {
        return None;
    }
    let body = message_body(msg, |part| {
        let kind = part.get("type").and_then(Value::as_str).unwrap_or("");
        if kind == "text" {
            return part.get("text").and_then(Value::as_str).map(str::to_owned);
        }
        if matches!(kind, "tool_use" | "toolCall") {
            let args = part.get("arguments").or_else(|| part.get("input"))?;
            let questions = args.get("questions").and_then(Value::as_array)?;
            let asked: Vec<&str> = questions
                .iter()
                .filter_map(|q| q.get("question").and_then(Value::as_str))
                .collect();
            if !asked.is_empty() {
                return Some(format!("Asked: {}", asked.join(" ")));
            }
        }
        None
    });
    let cleaned = strip_scaffolding(&body);
    if cleaned.is_empty() {
        return None;
    }
    let text = if cleaned.chars().count() > 500 {
        let head: String = cleaned.chars().take(499).collect();
        format!("{head}…")
    } else {
        cleaned
    };
    Some(json!({ "role": role, "text": text }))
}

pub(super) fn message_body<F>(msg: &Value, part_fn: F) -> String
where
    F: Fn(&Value) -> Option<String>,
{
    if let Some(text) = msg.get("content").and_then(Value::as_str) {
        return text.to_owned();
    }
    if let Some(parts) = msg.get("content").and_then(Value::as_array) {
        return parts
            .iter()
            .filter_map(part_fn)
            .collect::<Vec<_>>()
            .join("\n");
    }
    msg.get("text")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned()
}
