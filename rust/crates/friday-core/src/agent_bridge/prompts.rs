use std::collections::BTreeMap;
use std::sync::{Arc, PoisonError};

use serde_json::{Value, json};
use uuid::Uuid;

use super::BridgeCore;
use super::format::encode_prompt_answers;
use super::types::{IslandPromptItem, PromptAnswer, PromptKind, PromptReplyMode, PromptSubmission};

pub(super) fn random_uuid_v4() -> String {
    let mut bytes = [0u8; 16];
    let _ok = getrandom::fill(&mut bytes);
    Uuid::from_bytes(bytes).to_string().to_lowercase()
}

impl BridgeCore {
    pub(super) fn enqueue_prompt(self: &Arc<Self>, item: IslandPromptItem, conn_id: Option<u64>) {
        {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let id = item.id.clone();
            guard.pending_by_id.insert(id.clone(), item);
            if let Some(cid) = conn_id {
                guard.item_to_conn.insert(id, cid);
            }
        }
        self.sync_prompts();
        self.dispatch_when_away();
    }

    pub(super) fn dispatch_when_away(self: &Arc<Self>) {
        let is_away = self.idle.is_user_away();
        let to_dispatch: Vec<IslandPromptItem> = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let waiting: Vec<IslandPromptItem> = guard
                .pending_by_id
                .values()
                .filter(|item| {
                    !guard.phone_dispatched_ids.contains(&item.id)
                        && !guard.interacted_ids.contains(&item.id)
                })
                .cloned()
                .collect();
            if waiting.is_empty() || is_away {
                if let Some(handle) = guard.away_watch.take() {
                    handle.abort();
                }
                for item in &waiting {
                    guard.phone_dispatched_ids.insert(item.id.clone());
                }
                waiting
            } else {
                if guard.away_watch.is_none() {
                    let core = Arc::clone(self);
                    let interval = self.away_interval;
                    guard.away_watch = Some(tokio::spawn(async move {
                        tokio::time::sleep(interval).await;
                        {
                            let mut g = core.state.lock().unwrap_or_else(PoisonError::into_inner);
                            g.away_watch = None;
                        }
                        core.dispatch_when_away();
                    }));
                }
                Vec::new()
            }
        };
        if let Some(phone) = &self.phone {
            for item in to_dispatch {
                let phone = Arc::clone(phone);
                tokio::spawn(async move {
                    phone.publish(item).await;
                });
            }
        }
    }

    pub(super) fn forget(&self, id: &str, drop_conn: bool) -> Option<IslandPromptItem> {
        let (removed, clear_remote) = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard.interacted_ids.remove(id);
            if drop_conn {
                guard.item_to_conn.remove(id);
            }
            let was_phone = guard.phone_dispatched_ids.remove(id);
            (guard.pending_by_id.remove(id), was_phone)
        };
        if clear_remote && let Some(phone) = &self.phone {
            let phone = Arc::clone(phone);
            let id_owned = id.to_owned();
            tokio::spawn(async move {
                phone.clear(id_owned).await;
            });
        }
        removed
    }

    pub(super) fn clear_session_prompts(&self, session_id: &str, only_finished: bool) {
        let ids: Vec<String> = {
            let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard
                .pending_by_id
                .values()
                .filter(|item| {
                    item.session_id == session_id
                        && (!only_finished || item.kind == PromptKind::AgentFinished)
                })
                .map(|item| item.id.clone())
                .collect()
        };
        if ids.is_empty() {
            return;
        }
        for id in &ids {
            self.forget(id, true);
        }
        self.sync_prompts();
    }

    pub(super) fn sync_prompts(&self) {
        let mut ordered: Vec<IslandPromptItem> = {
            let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard.pending_by_id.values().cloned().collect()
        };
        ordered.sort_by_key(|a| std::cmp::Reverse(a.created_at));
        let _prev = self.prompts_tx.send_replace(ordered);
    }

    pub(super) fn publish_sessions(&self) {
        let list = self
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .sessions
            .clone();
        let _prev = self.sessions_tx.send_replace(list);
    }

    pub(super) fn send_wire(&self, conn_id: u64, payload: &Value) {
        let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(server) = &guard.server {
            server.send(conn_id, payload);
        }
    }

    pub(super) fn send_prompt_wire(&self, conn_id: u64, text: &str, mode: &str) {
        self.send_wire(
            conn_id,
            &json!({
                "type": "send_prompt",
                "request_id": random_uuid_v4(),
                "text": text,
                "mode": mode,
            }),
        );
    }

    pub(super) fn send_answer_wire(
        &self,
        conn_id: u64,
        request_id: &str,
        answers: &BTreeMap<String, PromptAnswer>,
        comment: &str,
    ) {
        self.send_wire(
            conn_id,
            &json!({
                "type": "answer_question",
                "request_id": request_id,
                "answers": encode_prompt_answers(answers),
                "comment": comment,
                "cancelled": false,
            }),
        );
    }

    pub(super) fn submit_inner(&self, submission: PromptSubmission) {
        let id = submission.item_id.clone();
        let conn = self
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .item_to_conn
            .get(&id)
            .copied();
        let Some(item) = self.forget(&id, false) else {
            return;
        };
        self.sync_prompts();
        if item.kind == PromptKind::FridayQuestion || submission.mode != PromptReplyMode::AskFriday
        {
            self.state
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .item_to_conn
                .remove(&id);
        }
        if item.kind == PromptKind::FridayQuestion {
            let responder = self
                .state
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .friday_questions
                .remove(&id);
            if let Some(tx) = responder {
                let _sent = tx.send(json!({
                    "status": "answered",
                    "answers": encode_prompt_answers(&submission.answers),
                    "text": submission.text,
                }));
            }
            return;
        }
        if submission.mode == PromptReplyMode::AskFriday {
            if let Some(handler) = &self.ask_friday {
                handler.open_ask_friday(item, submission);
            }
            return;
        }
        match item.kind {
            PromptKind::AgentQuestion => {
                if let Some(cid) = conn {
                    self.send_answer_wire(cid, &id, &submission.answers, &submission.text);
                }
            }
            PromptKind::AgentFinished => {
                let trimmed = submission.text.trim();
                if !trimmed.is_empty()
                    && let Some(cid) = conn
                {
                    self.send_prompt_wire(cid, trimmed, "follow_up");
                }
            }
            PromptKind::FridayQuestion => {}
        }
    }
}
