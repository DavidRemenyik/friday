use std::collections::BTreeSet;
use std::fs;
use std::path::Path;
use std::sync::Arc;

use friday_setup::config::SUBAGENT_MODEL;
use friday_setup::prompts::SUBAGENT_SUMMARY;
use serde_json::Value;

use crate::log::Log;
use crate::model::{NoopToolExecutor, StructuredRequest, Vertex};

use super::types::{Job, Stage, SubagentFuture, SubagentSummarizer};

pub fn title_from_goal(goal: &str) -> String {
    if goal.chars().count() > 60 {
        let prefix: String = goal.chars().take(57).collect();
        format!("{prefix}…")
    } else {
        goal.to_owned()
    }
}

pub fn agent_label(agent: &str) -> String {
    match agent {
        "casual" => "Casual".to_owned(),
        "omo" | "Friday Agents" | "Friday Chat" => "Complex".to_owned(),
        other => other.to_owned(),
    }
}

pub fn project_context(folder: &str, goal: &str) -> String {
    let root = Path::new(folder);
    let words: BTreeSet<String> = goal
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.chars().count() > 3)
        .map(str::to_owned)
        .collect();

    let mut candidates = vec!["README.md".to_owned()];
    if let Ok(entries) = fs::read_dir(root.join("docs")) {
        let mut docs: Vec<String> = entries
            .flatten()
            .filter_map(|e| e.file_name().into_string().ok())
            .filter(|name| {
                Path::new(name)
                    .extension()
                    .is_some_and(|ext| ext.eq_ignore_ascii_case("md"))
            })
            .collect();
        docs.sort();
        docs.truncate(200);
        candidates.extend(docs.into_iter().map(|d| format!("docs/{d}")));
    }

    let read_head = |rel: &str, max_chars: usize| -> String {
        fs::read_to_string(root.join(rel))
            .map(|text| text.chars().take(max_chars).collect())
            .unwrap_or_default()
    };

    let mut scored: Vec<(String, String, usize)> = candidates
        .into_iter()
        .filter_map(|rel| {
            let text = read_head(&rel, 2000);
            if text.is_empty() {
                return None;
            }
            let haystack = format!("{rel} {text}").to_lowercase();
            let score = words
                .iter()
                .filter(|w| haystack.contains(w.as_str()))
                .count();
            (score > 0).then_some((rel, text, score))
        })
        .collect();
    scored.sort_by_key(|a| std::cmp::Reverse(a.2));
    scored.truncate(3);

    let mut sections = Vec::new();
    let agents_md = read_head("AGENTS.md", 3000);
    if !agents_md.is_empty() {
        sections.push(format!("AGENTS.md:\n{agents_md}"));
    }
    for (rel, text, _) in scored {
        let clipped: String = text.chars().take(1500).collect();
        sections.push(format!("{rel}:\n{clipped}"));
    }
    sections.join("\n\n")
}

pub fn build_summary_prompt(job: &Job, stage: Stage, text: &str) -> String {
    let context = project_context(&job.folder, &job.goal);
    let goal: String = job.goal.chars().take(1500).collect();
    let last_ask: String = job.last_ask.chars().take(1200).collect();
    let sent: String = text.chars().take(6000).collect();
    format!(
        "Kind: {}\nThe job the user handed off: {goal}\nThe latest instruction to the agent: {last_ask}\nProject notes:\n{context}\n\nWhat the agent sent:\n{sent}",
        stage.as_str()
    )
}

#[derive(Debug)]
pub struct VertexSummarizer {
    vertex: Arc<Vertex>,
}

impl VertexSummarizer {
    pub fn new(vertex: Arc<Vertex>) -> Self {
        Self { vertex }
    }
}

impl SubagentSummarizer for VertexSummarizer {
    fn summarize<'a>(&'a self, prompt: &'a str) -> SubagentFuture<'a, Option<String>> {
        let vertex = Arc::clone(&self.vertex);
        let prompt = prompt.to_owned();
        Box::pin(async move {
            let req = StructuredRequest::new(SUBAGENT_MODEL, SUBAGENT_SUMMARY, &prompt);
            match vertex.structured(&req, &NoopToolExecutor).await {
                Ok(result) => {
                    let summary = result
                        .get("summary")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .trim()
                        .to_owned();
                    (!summary.is_empty()).then_some(summary)
                }
                Err(err) => {
                    Log::write(&format!("subagents: summary failed: {err}"));
                    None
                }
            }
        })
    }
}
