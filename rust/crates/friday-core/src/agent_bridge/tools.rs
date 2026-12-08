use std::collections::BTreeMap;
use std::sync::PoisonError;

use serde_json::{Value, json};

use super::AgentBridge;
use super::format::parse_questions;
use super::types::PromptAnswer;

impl AgentBridge {
    pub async fn run_tool(&self, name: &str, args: &Value) -> Option<Value> {
        match name {
            "ask_question" => {
                let raw = args
                    .get("questions")
                    .and_then(Value::as_array)
                    .map_or(&[][..], Vec::as_slice);
                let questions = parse_questions(raw);
                Some(self.ask_question(questions, None).await)
            }
            "agent_list_sessions" => Some(self.tool_list_sessions()),
            "agent_read_context" => Some(self.tool_read_context(args).await),
            "agent_send_prompt" => Some(self.tool_send_prompt(args)),
            "agent_answer_question" => Some(self.tool_answer_question(args)),
            "agent_stop" => Some(self.tool_stop(args).await),
            _ => None,
        }
    }

    fn tool_list_sessions(&self) -> Value {
        let mut rows: Vec<Value> = self
            .sessions()
            .into_iter()
            .map(|s| {
                json!({
                    "agent": s.agent,
                    "session_id": s.session_id,
                    "title": s.title,
                    "cwd": s.cwd,
                    "surface": s.surface,
                    "state": s.state,
                    "pane_id": s.pane_id,
                })
            })
            .collect();
        if let Some(hooks) = &self.core.subagents {
            for job in hooks.list_subagents() {
                rows.push(json!({
                    "agent": job.agent,
                    "session_id": job.thread_id,
                    "title": job.title,
                    "cwd": job.folder,
                    "surface": "friday-subagent",
                    "state": job.stage,
                }));
            }
        }
        json!({ "sessions": rows })
    }

    fn tool_send_prompt(&self, args: &Value) -> Value {
        let sid = args
            .get("session_id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim();
        let text = args
            .get("text")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim();
        let mode = if args.get("mode").and_then(Value::as_str) == Some("steer") {
            "steer"
        } else {
            "follow_up"
        };
        if text.is_empty() {
            return json!({ "error": "Prompt text is empty." });
        }
        let conn_id = self
            .core
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .sessions
            .iter()
            .find(|s| s.session_id == sid)
            .map(|s| s.conn_id);
        let Some(cid) = conn_id else {
            return json!({ "error": format!("No live connected session with id {sid}.") });
        };
        self.core.send_prompt_wire(cid, text, mode);
        json!({ "sent": true, "session_id": sid })
    }

    fn tool_answer_question(&self, args: &Value) -> Value {
        let req_id = args
            .get("request_id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim();
        let conn = (!req_id.is_empty())
            .then(|| {
                self.core
                    .state
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .item_to_conn
                    .get(req_id)
                    .copied()
            })
            .flatten();
        let Some(cid) = conn else {
            return json!({ "error": format!("No open question with request_id {req_id}.") });
        };
        let qid = args
            .get("question_id")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .unwrap_or("q1")
            .to_owned();
        let selected: Vec<String> = args
            .get("selected")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .filter_map(Value::as_str)
                    .map(str::to_owned)
                    .collect()
            })
            .unwrap_or_default();
        let text = args
            .get("text")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_owned();
        let mut answers = BTreeMap::new();
        if !selected.is_empty() || !text.is_empty() {
            answers.insert(
                qid,
                PromptAnswer {
                    selected,
                    text: text.clone(),
                },
            );
        }
        self.core.forget(req_id, true);
        self.core.sync_prompts();
        self.core.send_answer_wire(cid, req_id, &answers, &text);
        json!({ "answered": true, "request_id": req_id })
    }
}
