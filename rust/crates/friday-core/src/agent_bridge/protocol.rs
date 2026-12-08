use std::sync::{Arc, PoisonError};

use serde_json::{Value, json};

use crate::log::Log;

use super::BridgeCore;
use super::types::ConnectedSession;

impl BridgeCore {
    pub(super) fn handle_message(self: &Arc<Self>, connection: u64, payload: &Value) {
        let Some(msg_type) = payload.get("type").and_then(Value::as_str) else {
            return;
        };
        let fd = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            if msg_type == "hello" {
                guard.greeted_conns.insert(connection);
            }
            if guard.greeted_conns.contains(&connection) {
                connection
            } else {
                payload
                    .get("session_id")
                    .and_then(Value::as_str)
                    .and_then(|sid| {
                        guard
                            .sessions
                            .iter()
                            .find(|s| s.session_id == sid)
                            .map(|s| s.conn_id)
                    })
                    .unwrap_or(connection)
            }
        };
        match msg_type {
            "hello" => self.handle_hello(fd, payload),
            "session_update" => {
                if !self.holds_finish(fd, payload) {
                    self.handle_session_update(fd, payload);
                }
            }
            "turn_finished" => {
                if !self.holds_finish(fd, payload) {
                    self.handle_turn_finished(fd, payload);
                }
            }
            "question_opened" => self.handle_question_opened(fd, payload),
            "question_resolved" => self.handle_question_resolved(payload),
            "prompt_ack" if payload.get("ok").and_then(Value::as_bool) == Some(false) => {
                let err = payload
                    .get("error")
                    .and_then(Value::as_str)
                    .unwrap_or("unknown");
                Log::write(&format!("agent bridge: prompt failed: {err}"));
            }
            _ => {}
        }
    }

    fn handle_hello(&self, fd: u64, payload: &Value) {
        let Some(session) = self.validate_hello(fd, payload) else {
            return;
        };
        let agent = session.agent.clone();
        let surface = session.surface.clone();
        let session_id = session.session_id.clone();
        {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard
                .conn_to_session
                .retain(|k, v| !(v == &session_id && *k != fd));
            guard.conn_to_session.insert(fd, session_id.clone());
            guard
                .sessions
                .retain(|s| s.session_id != session_id && s.conn_id != fd);
            guard.sessions.push(session);
        }
        self.publish_sessions();
        self.send_wire(
            fd,
            &json!({ "type": "hello_ack", "version": 1, "accepted": true }),
        );
        Log::write(&format!(
            "agent bridge: connected {agent} ({surface}) session={session_id}"
        ));
    }

    fn validate_hello(&self, fd: u64, payload: &Value) -> Option<ConnectedSession> {
        let interactive = payload
            .get("interactive")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let surface = payload
            .get("surface")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_lowercase();
        let allowed = matches!(surface.as_str(), "tui" | "desktop" | "ide" | "custom");
        if !interactive || !allowed || !self.settings.agent_bridge_enabled() {
            self.send_wire(
                fd,
                &json!({ "type": "hello_ack", "version": 1, "accepted": false, "reason": "non_interactive" }),
            );
            return None;
        }
        let agent = payload
            .get("agent")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_owned();
        let session_id = payload
            .get("session_id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_owned();
        if agent.is_empty() || session_id.is_empty() {
            self.send_wire(
                fd,
                &json!({ "type": "hello_ack", "version": 1, "accepted": false, "reason": "missing_identity" }),
            );
            return None;
        }
        let thread_id = str_field(payload, "thread_id");
        if !thread_id.is_empty()
            && self
                .subagents
                .as_ref()
                .is_some_and(|hooks| hooks.has_handoff_thread(&thread_id))
        {
            self.send_wire(
                fd,
                &json!({ "type": "hello_ack", "version": 1, "accepted": false, "reason": "friday_handoff" }),
            );
            return None;
        }
        let display_agent = if thread_id.is_empty() {
            agent
        } else {
            self.subagents
                .as_ref()
                .map_or(agent.clone(), |hooks| hooks.label(&agent))
        };
        let capabilities = payload
            .get("capabilities")
            .and_then(Value::as_array)
            .map_or_else(
                || vec!["prompt".to_owned(), "question".to_owned()],
                |items| {
                    items
                        .iter()
                        .filter_map(Value::as_str)
                        .map(str::to_owned)
                        .collect()
                },
            );
        Some(ConnectedSession {
            conn_id: fd,
            agent: display_agent,
            session_id,
            title: str_field(payload, "title"),
            cwd: str_field(payload, "cwd"),
            surface,
            pid: payload.get("pid").and_then(Value::as_i64).unwrap_or(0),
            tty: str_field(payload, "tty"),
            pane_id: str_field(payload, "pane_id"),
            transcript_path: str_field(payload, "transcript_path"),
            state: "idle".to_owned(),
            latest_output: String::new(),
            step: String::new(),
            step_index: 0,
            total_steps: 0,
            progress: None,
            capabilities,
            thread_id,
        })
    }
}

pub(super) fn str_field(payload: &Value, key: &str) -> String {
    payload
        .get(key)
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned()
}

pub(super) fn non_empty_field(payload: &Value, key: &str) -> Option<String> {
    payload
        .get(key)
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
}
