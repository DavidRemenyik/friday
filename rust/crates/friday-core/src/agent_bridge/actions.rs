use std::collections::BTreeMap;
use std::sync::PoisonError;
use std::time::SystemTime;

use serde_json::{Value, json};
use tokio::sync::oneshot;

use crate::log::Log;

use super::AgentBridge;
use super::prompts::random_uuid_v4;
use super::types::{
    IslandPromptItem, PromptAnswer, PromptKind, PromptQuestion, PromptReplyMode, PromptSubmission,
};

impl AgentBridge {
    pub fn mark_interacted(&self, id: &str) {
        self.core
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .interacted_ids
            .insert(id.to_owned());
    }

    pub fn dismiss(&self, id: &str) {
        let _removed = self.core.forget(id, true);
        self.core.sync_prompts();
        let cont = self
            .core
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .friday_questions
            .remove(id);
        if let Some(tx) = cont {
            let _sent = tx.send(json!({ "status": "cancelled", "answers": {} }));
        }
    }

    pub fn steer(&self, session_id: &str, text: &str) -> bool {
        let trimmed = text.trim();
        if trimmed.is_empty() {
            return false;
        }
        let conn = self
            .core
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .sessions
            .iter()
            .find(|s| s.session_id == session_id)
            .map(|s| s.conn_id);
        let Some(cid) = conn else {
            return false;
        };
        self.core.send_prompt_wire(cid, trimmed, "steer");
        true
    }

    pub async fn ask_question(&self, questions: Vec<PromptQuestion>, id: Option<String>) -> Value {
        let Some(first) = questions.first() else {
            return json!({ "error": "Provide at least one question." });
        };
        let item_id = id.unwrap_or_else(|| format!("friday-q-{}", random_uuid_v4()));
        let summary = if questions.len() > 1 {
            format!("{} questions", questions.len())
        } else {
            String::new()
        };
        let item = IslandPromptItem {
            id: item_id.clone(),
            kind: PromptKind::FridayQuestion,
            agent: "Friday".to_owned(),
            session_id: String::new(),
            session_title: String::new(),
            cwd: String::new(),
            surface: String::new(),
            preview: first.question.clone(),
            summary,
            questions,
            created_at: SystemTime::now(),
        };
        let (tx, rx) = oneshot::channel();
        self.core
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .friday_questions
            .insert(item_id, tx);
        self.core.enqueue_prompt(item, None);
        rx.await
            .unwrap_or_else(|_| json!({ "status": "cancelled", "answers": {} }))
    }

    pub fn handle_submission(&self, submission: PromptSubmission) {
        self.core.submit_inner(submission);
    }

    pub fn handle_remote_reply(
        &self,
        event_id: &str,
        mode: &str,
        answers: BTreeMap<String, PromptAnswer>,
        text: &str,
        session_id: Option<&str>,
    ) {
        Log::write(&format!(
            "agent bridge: remote reply for {event_id} mode={mode}"
        ));
        let is_pending = self
            .core
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .pending_by_id
            .contains_key(event_id);
        if is_pending {
            let reply_mode = if mode == "ask_friday" {
                PromptReplyMode::AskFriday
            } else {
                PromptReplyMode::Direct
            };
            self.handle_submission(PromptSubmission {
                item_id: event_id.to_owned(),
                mode: reply_mode,
                answers,
                text: text.to_owned(),
            });
            return;
        }
        let trimmed = text.trim();
        if trimmed.is_empty() {
            return;
        }
        let conn = {
            let guard = self
                .core
                .state
                .lock()
                .unwrap_or_else(PoisonError::into_inner);
            session_id
                .and_then(|sid| guard.sessions.iter().find(|s| s.session_id == sid))
                .or_else(|| guard.sessions.iter().find(|s| s.session_id == event_id))
                .map(|s| s.conn_id)
        };
        if let Some(cid) = conn {
            self.core.send_prompt_wire(cid, trimmed, "follow_up");
        }
    }
}
