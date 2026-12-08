use std::collections::BTreeMap;
use std::sync::Arc;

use serde_json::{Value, json};

use crate::agent_bridge::types::{
    BridgeFuture, PromptAnswer, SubagentBridgeHooks, SubagentSummary,
};

use super::context::agent_label;
use super::runner::Subagents;
use super::types::{ReplyInput, Stage};

impl Subagents {
    pub async fn serve(self: &Arc<Self>, input: &Value) -> Value {
        let id = input.get("id").and_then(Value::as_str).unwrap_or("");
        let op = input.get("op").and_then(Value::as_str).unwrap_or("");
        let job = self.lock().jobs.iter().find(|j| j.id == id).cloned();
        if op != "tasks" && job.is_none() {
            return json!({ "error": format!("No hand-off with id {id}.") });
        }
        match op {
            "tasks" => serve_tasks(&self.jobs()),
            "read" => {
                let raw_limit = input
                    .get("limit")
                    .and_then(Value::as_u64)
                    .and_then(|v| usize::try_from(v).ok())
                    .unwrap_or(6);
                let limit = raw_limit.clamp(2, 20);
                let Some(job) = job.filter(|j| j.runner.is_none() && !j.thread_id.is_empty())
                else {
                    return json!({ "error": "Couldn't read this hand-off's thread." });
                };
                let Some(desk) = self.configured_desk() else {
                    return json!({ "error": "Couldn't read this hand-off's thread." });
                };
                match desk.messages(&job.thread_id, limit).await {
                    Some(messages) => json!({ "id": id, "messages": messages }),
                    None => json!({ "error": "Couldn't read this hand-off's thread." }),
                }
            }
            "reply" => {
                let text = input
                    .get("text")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim();
                let Some(job) = job.filter(|_| !text.is_empty()) else {
                    return json!({ "error": "Nothing to send." });
                };
                match job.stage {
                    Stage::Question => {
                        return json!({ "error": "It is waiting on a question: answer it first." });
                    }
                    Stage::Working => self.steer(id, text),
                    Stage::Result | Stage::Problem => self.reply(ReplyInput {
                        id: id.to_owned(),
                        answers: BTreeMap::new(),
                        text: text.to_owned(),
                    }),
                }
                json!({ "sent": true })
            }
            "answer" => {
                let Some(job) = job.filter(|j| j.stage == Stage::Question) else {
                    return json!({ "error": "This hand-off has no open question." });
                };
                let answers = parse_answer_items(&job, input);
                if answers.is_empty() {
                    return json!({ "error": "No answer given." });
                }
                self.reply(ReplyInput {
                    id: id.to_owned(),
                    answers,
                    text: String::new(),
                });
                json!({ "answered": true })
            }
            other => json!({ "error": format!("Friday has no op called {other}.") }),
        }
    }
}

fn serve_tasks(jobs: &[super::types::Job]) -> Value {
    let rows: Vec<Value> = jobs
        .iter()
        .map(|j| {
            let mut row = json!({
                "id": j.id,
                "title": j.title,
                "agent": j.agent,
                "folder": j.folder,
                "stage": j.stage.as_str(),
                "asked": j.last_ask,
                "summary": j.summary,
            });
            if j.stage == Stage::Question
                && let Value::Object(ref mut map) = row
            {
                let qs: Vec<Value> = j
                    .questions
                    .iter()
                    .map(|q| {
                        json!({
                            "id": q.id,
                            "question": q.question,
                            "options": q.options.iter().map(|o| o.label.clone()).collect::<Vec<_>>(),
                            "multiSelect": q.multi_select,
                        })
                    })
                    .collect();
                map.insert("questions".to_owned(), Value::Array(qs));
            }
            row
        })
        .collect();
    json!({ "tasks": rows })
}

fn parse_answer_items(job: &super::types::Job, input: &Value) -> BTreeMap<String, PromptAnswer> {
    let mut answers = BTreeMap::new();
    let Some(items) = input.get("answers").and_then(Value::as_array) else {
        return answers;
    };
    for item in items {
        let qid = item
            .get("question_id")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .or_else(|| job.questions.first().map(|q| q.id.as_str()))
            .unwrap_or("")
            .to_owned();
        if qid.is_empty() {
            continue;
        }
        let selected = item
            .get("selected")
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .filter_map(Value::as_str)
                    .map(str::to_owned)
                    .collect()
            })
            .unwrap_or_default();
        let text = item
            .get("text")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned();
        answers.insert(qid, PromptAnswer { selected, text });
    }
    answers
}

impl SubagentBridgeHooks for Subagents {
    fn has_handoff_thread(&self, thread_id: &str) -> bool {
        !thread_id.is_empty() && self.lock().jobs.iter().any(|j| j.thread_id == thread_id)
    }

    fn label(&self, agent: &str) -> String {
        agent_label(agent)
    }

    fn list_subagents(&self) -> Vec<SubagentSummary> {
        self.jobs()
            .into_iter()
            .map(|j| SubagentSummary {
                agent: j.agent,
                thread_id: j.thread_id,
                title: j.title,
                folder: j.folder,
                stage: j.stage.as_str().to_owned(),
            })
            .collect()
    }

    fn read_subagent_messages(
        &self,
        thread_id: &str,
        limit: usize,
    ) -> BridgeFuture<'_, Option<Vec<Value>>> {
        let thread_id = thread_id.to_owned();
        Box::pin(async move {
            let desk = self.configured_desk()?;
            desk.messages(&thread_id, limit).await
        })
    }
}
