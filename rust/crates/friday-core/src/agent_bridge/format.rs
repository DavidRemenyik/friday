use std::collections::BTreeMap;
use std::sync::OnceLock;

use regex::Regex;
use serde_json::{Map, Value, json};

use super::transcript::strip_scaffolding;
use super::types::{PromptAnswer, PromptOption, PromptQuestion};

pub fn fallback_summary(assistant: &str, title: &str) -> String {
    static FOR_YOU: OnceLock<Option<Regex>> = OnceLock::new();
    static STOP_LINE: OnceLock<Option<Regex>> = OnceLock::new();
    let mut body = strip_scaffolding(assistant).replace('\r', "");
    if let Some(re) = FOR_YOU.get_or_init(|| Regex::new(r"(?im)^For you:\s*").ok())
        && let Some(m) = re.find(&body)
    {
        body = body.get(m.end()..).unwrap_or("").to_owned();
        if let Some(stop_re) = STOP_LINE.get_or_init(|| Regex::new(r"(?im)^(Now|Next):").ok())
            && let Some(stop) = stop_re.find(&body)
        {
            body = body.get(..stop.start()).unwrap_or("").to_owned();
        }
    }
    let cleaned = body
        .lines()
        .map(str::trim)
        .filter(|line| {
            !line.is_empty()
                && !line.starts_with("```")
                && !line.starts_with("Ask:")
                && !line.starts_with("Now:")
                && !line.starts_with("Next:")
        })
        .take(4)
        .collect::<Vec<_>>()
        .join("\n");
    if !cleaned.is_empty() {
        return if cleaned.chars().count() > 360 {
            let prefix: String = cleaned.chars().take(357).collect();
            format!("{prefix}…")
        } else {
            cleaned
        };
    }
    if title.is_empty() {
        "Finished its current turn.".to_owned()
    } else {
        format!("Finished: {title}")
    }
}

pub fn compact_preview(prefix: &str, text: &str) -> String {
    let single = text.replace('\n', " ");
    let trimmed = single.trim();
    if trimmed.is_empty() {
        return prefix.to_owned();
    }
    if trimmed.chars().count() > 72 {
        let head: String = trimmed.chars().take(69).collect();
        format!("{head}…")
    } else {
        trimmed.to_owned()
    }
}

pub fn parse_questions(raw: &[Value]) -> Vec<PromptQuestion> {
    raw.iter()
        .enumerate()
        .filter_map(|(idx, item)| {
            let question = item
                .get("question")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .to_owned();
            if question.is_empty() {
                return None;
            }
            let id = item
                .get("id")
                .and_then(Value::as_str)
                .filter(|s| !s.is_empty())
                .map_or_else(|| format!("q{}", idx + 1), str::to_owned);
            let header = item
                .get("header")
                .and_then(Value::as_str)
                .filter(|s| !s.is_empty())
                .map_or_else(|| format!("Question {}", idx + 1), str::to_owned);
            let multi_select = item
                .get("multi_select")
                .or_else(|| item.get("multiSelect"))
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let options = item
                .get("options")
                .and_then(Value::as_array)
                .map(|opts| {
                    opts.iter()
                        .filter_map(|opt| {
                            let label = opt
                                .get("label")
                                .and_then(Value::as_str)
                                .unwrap_or("")
                                .trim()
                                .to_owned();
                            if label.is_empty() {
                                return None;
                            }
                            let description = opt
                                .get("description")
                                .and_then(Value::as_str)
                                .unwrap_or("")
                                .trim()
                                .to_owned();
                            Some(PromptOption { label, description })
                        })
                        .collect()
                })
                .unwrap_or_default();
            Some(PromptQuestion {
                id,
                header,
                question,
                options,
                multi_select,
            })
        })
        .collect()
}

pub fn encode_prompt_answers(answers: &BTreeMap<String, PromptAnswer>) -> Value {
    let mut map = Map::new();
    for (k, v) in answers {
        map.insert(k.clone(), json!({ "selected": v.selected, "text": v.text }));
    }
    Value::Object(map)
}
