use std::collections::{HashMap, HashSet};
use std::sync::PoisonError;

use serde_json::Value;
use tokio::sync::oneshot;
use tokio::task::JoinHandle;

use super::BridgeCore;
use super::socket::BridgeSocketServer;
use super::transcript::strip_scaffolding;
use super::types::{ConnectedSession, IslandPromptItem};

pub(super) struct HeldFinish {
    pub(super) payloads: Vec<Value>,
    pub(super) task: JoinHandle<()>,
}

#[derive(Default)]
pub(in crate::agent_bridge) struct BridgeState {
    pub(super) server: Option<BridgeSocketServer>,
    pub(super) event_task: Option<JoinHandle<()>>,
    pub(super) sessions: Vec<ConnectedSession>,
    pub(super) conn_to_session: HashMap<u64, String>,
    pub(super) greeted_conns: HashSet<u64>,
    pub(super) pending_by_id: HashMap<String, IslandPromptItem>,
    pub(super) item_to_conn: HashMap<String, u64>,
    pub(super) interacted_ids: HashSet<String>,
    pub(super) phone_dispatched_ids: HashSet<String>,
    pub(super) away_watch: Option<JoinHandle<()>>,
    pub(super) friday_questions: HashMap<String, oneshot::Sender<Value>>,
    pub(super) last_context: HashMap<String, (String, String)>,
    pub(super) held_finishes: HashMap<String, HeldFinish>,
}

impl BridgeCore {
    pub(super) fn handle_session_update(&self, fd: u64, payload: &Value) {
        let mut clear_sid: Option<String> = None;
        {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let Some(sid) = guard.conn_to_session.get(&fd).cloned() else {
                return;
            };
            let Some(session) = guard
                .sessions
                .iter_mut()
                .find(|s| s.session_id == sid && s.conn_id == fd)
            else {
                return;
            };
            if let Some(title) = payload.get("title").and_then(Value::as_str) {
                title.clone_into(&mut session.title);
            }
            if let Some(cwd) = payload.get("cwd").and_then(Value::as_str) {
                cwd.clone_into(&mut session.cwd);
            }
            if let Some(st) = payload.get("state").and_then(Value::as_str) {
                st.clone_into(&mut session.state);
                if st == "working" {
                    clear_sid = Some(sid);
                }
            }
            if let Some(path) = payload
                .get("transcript_path")
                .and_then(Value::as_str)
                .filter(|s| !s.is_empty())
            {
                path.clone_into(&mut session.transcript_path);
            }
            if let Some(output) = payload
                .get("latest_output")
                .or_else(|| payload.get("output"))
                .and_then(Value::as_str)
            {
                let cleaned = strip_scaffolding(output);
                if !cleaned.is_empty() {
                    let chars: Vec<char> = cleaned.chars().collect();
                    let start = chars.len().saturating_sub(2000);
                    session.latest_output = chars.get(start..).unwrap_or_default().iter().collect();
                }
            }
            if let Some(step) = payload.get("step").and_then(Value::as_str) {
                let trimmed = step.trim();
                if !trimmed.is_empty() {
                    trimmed.clone_into(&mut session.step);
                }
            }
            if let Some(idx) = payload.get("step_index").and_then(Value::as_u64) {
                session.step_index = usize::try_from(idx).unwrap_or(0);
            }
            if let Some(total) = payload.get("total_steps").and_then(Value::as_u64) {
                session.total_steps = usize::try_from(total).unwrap_or(0);
            }
            if let Some(progress) = payload.get("progress").and_then(Value::as_f64) {
                session.progress = Some(progress.clamp(0.0, 1.0));
            }
        }
        if let Some(sid) = clear_sid {
            self.clear_session_prompts(&sid, false);
        }
        self.publish_sessions();
    }
}
