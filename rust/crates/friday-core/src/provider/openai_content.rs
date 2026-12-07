use std::sync::LazyLock;

use regex::Regex;
use serde_json::{Map, Value, json};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Mode {
    Plain,
    Thinking,
    Markup,
}

#[derive(Debug, Clone)]
pub struct OpenAIContent {
    markup: String,
    pending: String,
    mode: Mode,
}

impl Default for OpenAIContent {
    fn default() -> Self {
        Self::new()
    }
}

const MARKERS: [&str; 2] = ["<tool_call", "<think>"];

impl OpenAIContent {
    pub const fn new() -> Self {
        Self {
            markup: String::new(),
            pending: String::new(),
            mode: Mode::Plain,
        }
    }

    pub fn markup(&self) -> &str {
        &self.markup
    }

    pub fn push(&mut self, text: &str) -> String {
        self.pending.push_str(text);
        let mut out = String::new();
        loop {
            match self.mode {
                Mode::Thinking => {
                    let Some(idx) = self.pending.find("</think>") else {
                        let keep = held_bytes(&self.pending, "</think>");
                        let cut = self.pending.len().saturating_sub(keep);
                        self.pending.drain(..cut);
                        return out;
                    };
                    let after = idx.saturating_add("</think>".len());
                    self.pending.drain(..after);
                    self.mode = Mode::Plain;
                }
                Mode::Markup => {
                    self.markup.push_str(&self.pending);
                    self.pending.clear();
                    return out;
                }
                Mode::Plain => {
                    let hit = MARKERS
                        .iter()
                        .filter_map(|&marker| self.pending.find(marker).map(|idx| (marker, idx)))
                        .min_by_key(|&(_, idx)| idx);
                    if let Some((marker, idx)) = hit {
                        if let Some(prefix) = self.pending.get(..idx) {
                            out.push_str(prefix);
                        }
                        let after = idx.saturating_add(marker.len());
                        self.pending.drain(..after);
                        if marker == "<tool_call" {
                            self.markup = marker.to_owned();
                            self.mode = Mode::Markup;
                        } else {
                            self.mode = Mode::Thinking;
                        }
                        continue;
                    }
                    let keep = MARKERS
                        .iter()
                        .map(|marker| held_bytes(&self.pending, marker))
                        .max()
                        .unwrap_or(0);
                    let cut = self.pending.len().saturating_sub(keep);
                    if let Some(prefix) = self.pending.get(..cut) {
                        out.push_str(prefix);
                    }
                    self.pending.drain(..cut);
                    return out;
                }
            }
        }
    }

    pub fn finish(&mut self) -> String {
        let rest = std::mem::take(&mut self.pending);
        if self.mode == Mode::Plain {
            rest
        } else {
            String::new()
        }
    }

    pub fn calls(text: &str) -> Vec<Value> {
        static BLOCK_RE: LazyLock<Option<Regex>> =
            LazyLock::new(|| Regex::new(r"(?s)<tool_call>(.*?)(?:</tool_call>|$)").ok());
        static FUNC_RE: LazyLock<Option<Regex>> =
            LazyLock::new(|| Regex::new(r"<function=([^>\s]+)>").ok());
        static PARAM_RE: LazyLock<Option<Regex>> =
            LazyLock::new(|| Regex::new(r"(?s)<parameter=([^>\s]+)>\s*(.*?)\s*</parameter>").ok());

        let Some(block_re) = BLOCK_RE.as_ref() else {
            return Vec::new();
        };
        let mut out = Vec::new();
        for (index, caps) in block_re.captures_iter(text).enumerate() {
            let Some(body_match) = caps.get(1) else {
                continue;
            };
            let body = body_match.as_str().trim();
            if let Ok(Value::Object(obj)) = serde_json::from_str::<Value>(body)
                && let Some(name) = obj.get("name").and_then(Value::as_str)
            {
                let args = obj
                    .get("arguments")
                    .filter(|v| v.is_object())
                    .cloned()
                    .unwrap_or_else(|| json!({}));
                out.push(json!({
                    "functionCall": {
                        "id": format!("call_{index}"),
                        "name": name,
                        "args": args,
                    }
                }));
            } else if let Some(func_re) = FUNC_RE.as_ref()
                && let Some(fn_caps) = func_re.captures(body)
                && let Some(name) = fn_caps.get(1).map(|m| m.as_str())
            {
                let mut arguments = Map::new();
                if let Some(param_re) = PARAM_RE.as_ref() {
                    for p_caps in param_re.captures_iter(body) {
                        if let (Some(k), Some(v)) = (p_caps.get(1), p_caps.get(2)) {
                            let val_str = v.as_str();
                            let parsed = serde_json::from_str::<Value>(val_str)
                                .unwrap_or_else(|_| Value::String(val_str.to_owned()));
                            arguments.insert(k.as_str().to_owned(), parsed);
                        }
                    }
                }
                out.push(json!({
                    "functionCall": {
                        "id": format!("call_{index}"),
                        "name": name,
                        "args": Value::Object(arguments),
                    }
                }));
            }
        }
        out
    }
}

fn held_bytes(text: &str, marker: &str) -> usize {
    let max_len = marker.len().saturating_sub(1).min(text.len());
    for len in (1..=max_len).rev() {
        if let Some(prefix) = marker.get(..len)
            && text.ends_with(prefix)
        {
            return len;
        }
    }
    0
}
