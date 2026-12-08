use std::sync::PoisonError;

use serde_json::{Value, json};

use super::AgentBridge;
use super::transcript::read_transcript_messages;

impl AgentBridge {
    pub(super) async fn tool_read_context(&self, args: &Value) -> Value {
        let sid = args
            .get("session_id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_owned();
        let max_messages = args
            .get("max_messages")
            .and_then(Value::as_u64)
            .and_then(|n| usize::try_from(n).ok())
            .unwrap_or(6)
            .clamp(2, 20);
        if let Some(hooks) = &self.core.subagents
            && let Some(job) = hooks
                .list_subagents()
                .into_iter()
                .find(|j| j.thread_id == sid)
        {
            let Some(messages) = hooks.read_subagent_messages(&sid, max_messages).await else {
                return json!({
                    "error": "Couldn't read this sub-agent's thread from Friday Agents Chat."
                });
            };
            if messages.is_empty() {
                return json!({ "error": "This sub-agent's thread has no messages yet." });
            }
            return json!({
                "session_id": sid,
                "agent": job.agent,
                "title": job.title,
                "cwd": job.folder,
                "messages": messages,
            });
        }
        let (session, cached) = {
            let guard = self
                .core
                .state
                .lock()
                .unwrap_or_else(PoisonError::into_inner);
            let session = guard.sessions.iter().find(|s| s.session_id == sid).cloned();
            let cached = guard.last_context.get(&sid).cloned();
            (session, cached)
        };
        let Some(session) = session else {
            return json!({ "error": format!("No live connected session with id {sid}.") });
        };
        let path = session.transcript_path.clone();
        let path_for_read = path.clone();
        let messages = tokio::task::spawn_blocking(move || {
            read_transcript_messages(&path_for_read, max_messages)
        })
        .await
        .unwrap_or_default();
        if !messages.is_empty() {
            return json!({
                "session_id": sid,
                "agent": session.agent,
                "title": session.title,
                "cwd": session.cwd,
                "messages": messages,
            });
        }
        if let Some((user, assistant)) = cached {
            return json!({
                "session_id": sid,
                "agent": session.agent,
                "title": session.title,
                "cwd": session.cwd,
                "messages": [
                    { "role": "user", "text": user },
                    { "role": "assistant", "text": assistant },
                ],
            });
        }
        let msg = if path.is_empty() {
            "This session did not share its transcript, so its conversation can't be read."
        } else {
            "No readable conversation was found in this session's transcript."
        };
        json!({ "error": msg })
    }

    pub(super) async fn tool_stop(&self, args: &Value) -> Value {
        let sid = args
            .get("session_id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_owned();
        let session = self
            .core
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .sessions
            .iter()
            .find(|s| s.session_id == sid)
            .cloned();
        let is_subagent = self
            .core
            .subagents
            .as_ref()
            .is_some_and(|hooks| hooks.has_handoff_thread(&sid));
        let thread_id = if is_subagent {
            sid.clone()
        } else {
            session
                .as_ref()
                .map(|s| s.thread_id.clone())
                .unwrap_or_default()
        };
        if thread_id.is_empty() {
            let msg = if session.is_none() {
                format!("No live connected session with id {sid}.")
            } else {
                "This session runs outside Friday Agents Chat, so Friday can't stop it. Tell the user to stop it where it runs.".to_owned()
            };
            return json!({ "error": msg });
        }
        if let Some(hooks) = &self.core.subagents {
            return hooks.stop_thread(&thread_id).await;
        }
        json!({ "error": "Couldn't stop it: Friday Agents Chat hook is not configured." })
    }
}
