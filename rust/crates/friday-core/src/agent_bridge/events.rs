use std::sync::{Arc, PoisonError};
use std::time::SystemTime;

use serde_json::Value;

use crate::log::Log;

use super::BridgeCore;
use super::format::{compact_preview, fallback_summary, parse_questions};
use super::prompts::random_uuid_v4;
use super::protocol::{non_empty_field, str_field};
use super::state::HeldFinish;
use super::transcript::{read_first_user_prompt, strip_scaffolding};
use super::types::{IslandPromptItem, PromptKind};

impl BridgeCore {
    pub(super) fn holds_finish(self: &Arc<Self>, fd: u64, payload: &Value) -> bool {
        let state = payload.get("state").and_then(Value::as_str);
        let msg_type = payload.get("type").and_then(Value::as_str);
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        let Some(sid) = guard.conn_to_session.get(&fd).cloned() else {
            return false;
        };
        if state == Some("working") {
            if let Some(held) = guard.held_finishes.remove(&sid) {
                held.task.abort();
            }
            return false;
        }
        if let Some(held) = guard.held_finishes.get_mut(&sid) {
            held.payloads.push(payload.clone());
            return true;
        }
        let was_working = guard
            .sessions
            .iter()
            .any(|s| s.session_id == sid && s.state == "working");
        if msg_type != Some("turn_finished") && !(state == Some("idle") && was_working) {
            return false;
        }
        if self.done_delay.is_zero() {
            return false;
        }
        let core = Arc::clone(self);
        let sid_clone = sid.clone();
        let delay = self.done_delay;
        let task = tokio::spawn(async move {
            tokio::time::sleep(delay).await;
            let payloads = {
                let mut g = core.state.lock().unwrap_or_else(PoisonError::into_inner);
                g.held_finishes.remove(&sid_clone).map(|h| h.payloads)
            };
            if let Some(items) = payloads {
                for item in items {
                    if item.get("type").and_then(Value::as_str) == Some("turn_finished") {
                        core.handle_turn_finished(fd, &item);
                    } else {
                        core.handle_session_update(fd, &item);
                    }
                }
            }
        });
        guard.held_finishes.insert(
            sid,
            HeldFinish {
                payloads: vec![payload.clone()],
                task,
            },
        );
        true
    }

    pub(super) fn handle_turn_finished(self: &Arc<Self>, fd: u64, payload: &Value) {
        if !self.settings.agent_bridge_enabled() {
            return;
        }
        let session = {
            let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let Some(sid) = guard.conn_to_session.get(&fd) else {
                return;
            };
            guard
                .sessions
                .iter()
                .find(|s| s.session_id == *sid && s.conn_id == fd)
                .cloned()
        };
        let Some(session) = session else {
            return;
        };
        self.clear_session_prompts(&session.session_id, true);
        let event_id = non_empty_field(payload, "event_id").unwrap_or_else(random_uuid_v4);
        let title = non_empty_field(payload, "title").unwrap_or_else(|| session.title.clone());
        let cwd = non_empty_field(payload, "cwd").unwrap_or_else(|| session.cwd.clone());
        let transcript_path = non_empty_field(payload, "transcript_path")
            .unwrap_or_else(|| session.transcript_path.clone());
        let cleaned_sp = strip_scaffolding(&str_field(payload, "session_prompt"));
        let session_prompt = if cleaned_sp.is_empty() {
            read_first_user_prompt(&transcript_path)
        } else {
            cleaned_sp
        };
        let cleaned_lu = strip_scaffolding(&str_field(payload, "last_user_message"));
        let last_user = if cleaned_lu.is_empty() {
            session_prompt.clone()
        } else {
            cleaned_lu
        };
        let last_assistant = str_field(payload, "last_assistant_message");
        {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard.last_context.insert(
                session.session_id.clone(),
                (last_user.clone(), last_assistant.clone()),
            );
        }
        let quick = fallback_summary(&last_assistant, &title);
        let preview = compact_preview("Finished", &quick);
        let item = IslandPromptItem {
            id: event_id.clone(),
            kind: PromptKind::AgentFinished,
            agent: session.agent.clone(),
            session_id: session.session_id.clone(),
            session_title: title.clone(),
            cwd,
            surface: session.surface.clone(),
            preview,
            summary: quick,
            questions: Vec::new(),
            created_at: SystemTime::now(),
        };
        self.enqueue_prompt(item, Some(fd));

        if !last_assistant.is_empty()
            && let Some(summarizer) = self.summarizer.clone()
        {
            let core = Arc::clone(self);
            let agent = session.agent;
            tokio::spawn(async move {
                let better = summarizer
                    .summarize(agent, title, session_prompt, last_user, last_assistant)
                    .await;
                if let Some(text) = better {
                    let updated = {
                        let mut guard = core.state.lock().unwrap_or_else(PoisonError::into_inner);
                        let on_phone = guard.phone_dispatched_ids.contains(&event_id);
                        guard.pending_by_id.get_mut(&event_id).map(|cur| {
                            cur.preview = compact_preview("Finished", &text);
                            cur.summary = text;
                            (cur.clone(), on_phone)
                        })
                    };
                    if let Some((item, on_phone)) = updated {
                        core.sync_prompts();
                        if on_phone && let Some(phone) = &core.phone {
                            phone.publish(item).await;
                        }
                    }
                }
            });
        }
    }

    pub(super) fn handle_question_opened(self: &Arc<Self>, fd: u64, payload: &Value) {
        if !self.settings.agent_bridge_enabled() {
            return;
        }
        let session = {
            let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let Some(sid) = guard.conn_to_session.get(&fd) else {
                return;
            };
            guard
                .sessions
                .iter()
                .find(|s| s.session_id == *sid && s.conn_id == fd)
                .cloned()
        };
        let Some(session) = session else {
            return;
        };
        let Some(request_id) = non_empty_field(payload, "request_id") else {
            return;
        };
        self.clear_session_prompts(&session.session_id, true);
        let raw_q = payload
            .get("questions")
            .and_then(Value::as_array)
            .map_or(&[][..], Vec::as_slice);
        let questions = parse_questions(raw_q);
        let Some(first_q) = questions.first() else {
            return;
        };
        let title = non_empty_field(payload, "title").unwrap_or_else(|| session.title.clone());
        let cwd = non_empty_field(payload, "cwd").unwrap_or_else(|| session.cwd.clone());
        let excerpt = str_field(payload, "context_excerpt").trim().to_owned();
        let preview = compact_preview("Question", &first_q.question);
        let item = IslandPromptItem {
            id: request_id,
            kind: PromptKind::AgentQuestion,
            agent: session.agent,
            session_id: session.session_id,
            session_title: title,
            cwd,
            surface: session.surface,
            preview,
            summary: excerpt,
            questions,
            created_at: SystemTime::now(),
        };
        self.enqueue_prompt(item, Some(fd));
    }

    pub(super) fn handle_question_resolved(&self, payload: &Value) {
        let Some(request_id) = non_empty_field(payload, "request_id") else {
            return;
        };
        self.forget(&request_id, true);
        self.sync_prompts();
    }

    pub(super) fn handle_disconnect(&self, fd: u64) {
        let (sid, stale_ids) = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard.greeted_conns.remove(&fd);
            let Some(sid) = guard.conn_to_session.remove(&fd) else {
                return;
            };
            if let Some(held) = guard.held_finishes.remove(&sid) {
                held.task.abort();
            }
            guard.sessions.retain(|s| s.conn_id != fd);
            let stale: Vec<String> = guard
                .item_to_conn
                .iter()
                .filter(|&(_, &v)| v == fd)
                .map(|(k, _)| k.clone())
                .collect();
            (sid, stale)
        };
        for id in &stale_ids {
            self.forget(id, true);
        }
        self.publish_sessions();
        if !stale_ids.is_empty() {
            self.sync_prompts();
        }
        Log::write(&format!("agent bridge: disconnected session={sid}"));
    }
}
