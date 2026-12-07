use std::sync::Arc;

use serde_json::{Map, Value, json};

use crate::log::Log;
use crate::voice::{ToolResponse, VoiceInput};

use super::actor::AgentActor;
use super::tools::ToolRegistry;
use super::types::AgentPhase;

pub const PLUGIN_STARTING_MESSAGE: &str = "It is starting. Say one brief 2 to 4 word intro like \"On it.\" and stop; its progress shows on screen and the result to speak arrives next. Do not call any tools.";
pub const PLUGIN_SUMMARY_MESSAGE: &str = "It is done. Keep talking as yourself, in the same tone and pace as your last sentence, and say exactly this in one turn, with nothing added before or after it and without calling any tools.";

#[derive(Debug, Default, Clone)]
#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors Swift Agent.VisualNarration state fields"
)]
pub struct VisualNarration {
    pub call: String,
    pub tool: String,
    pub reply: Option<Value>,
    pub cued: bool,
    pub speaking: bool,
    pub spoke: bool,
    pub done: bool,
}

impl VisualNarration {
    pub fn start(call: String, tool: String) -> Self {
        Self {
            call,
            tool,
            ..Self::default()
        }
    }

    pub fn active(&self) -> bool {
        !self.call.is_empty()
    }

    pub fn note_output_text(&mut self) {
        if self.speaking {
            self.spoke = true;
        }
    }

    pub fn queue_cue(&mut self, response: Value) {
        self.cued = true;
        self.reply = Some(response);
    }

    pub fn take_ready_cue(&mut self, replying: bool) -> Option<(String, ToolResponse)> {
        if !self.active() || self.speaking || replying {
            return None;
        }
        let response = self.reply.take()?;
        self.speaking = true;
        self.spoke = false;
        let label = response
            .get("say")
            .or_else(|| response.get("message"))
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_owned();
        let reply = when_idle_response(&self.call, &self.tool, response);
        Some((label, reply))
    }

    pub fn on_turn_complete(&mut self, replying: bool) -> Option<(String, ToolResponse)> {
        if self.speaking && self.spoke {
            self.speaking = false;
            self.spoke = false;
            if self.reply.is_some() {
                return self.take_ready_cue(replying);
            }
            if self.done {
                *self = Self::default();
            }
            return None;
        }
        if self.active() && !self.speaking && self.reply.is_some() {
            return self.take_ready_cue(replying);
        }
        None
    }
}

pub(super) enum NarrationUpdate {
    Progress { call_id: String, line: String },
    Completed { call_id: String, result: Value },
}

impl AgentActor {
    pub(super) fn plugin_aloud(&mut self, tool: String, id: String, args: Value) {
        self.rt.visual_narration = VisualNarration::start(id.clone(), tool.clone());
        let start_reply = when_idle_response(
            &id,
            &tool,
            json!({ "status": "ok", "message": PLUGIN_STARTING_MESSAGE }),
        );
        self.send_session(VoiceInput::ToolResponses {
            responses: vec![start_reply],
            screenshot: None,
        });
        let plugins = self.deps.plugins.clone();
        let tx = self.ch.narration_tx.clone();
        tokio::spawn(async move {
            let reply = if let Some(manager) = plugins {
                let progress_tx = tx.clone();
                let progress_id = id.clone();
                let speaker = Arc::new(move |line: &str| {
                    let _sent = progress_tx.try_send(NarrationUpdate::Progress {
                        call_id: progress_id.clone(),
                        line: line.to_owned(),
                    });
                });
                let tool_name = tool.clone();
                tokio::task::spawn_blocking(move || {
                    manager.call_tool(&tool_name, &args, Some(speaker))
                })
                .await
                .ok()
                .flatten()
                .unwrap_or_else(|| json!({ "error": "That extension is no longer installed." }))
            } else {
                json!({ "error": "That extension is no longer installed." })
            };
            let result = ToolRegistry::finished(reply);
            let _sent = tx
                .send(NarrationUpdate::Completed {
                    call_id: id,
                    result,
                })
                .await;
        });
    }

    pub(super) fn handle_narration_update(&mut self, update: NarrationUpdate) {
        match update {
            NarrationUpdate::Progress { call_id, line } => {
                if self.rt.visual_narration.call != call_id {
                    return;
                }
                Log::write(&format!(
                    "{}: progress: {line}",
                    self.rt.visual_narration.tool
                ));
                self.state.phase = AgentPhase::Acting;
                self.state.action_text = line;
                self.publish_state();
            }
            NarrationUpdate::Completed { call_id, result } => {
                if self.rt.visual_narration.call != call_id {
                    return;
                }
                let snippet: String = result.to_string().chars().take(300).collect();
                Log::write(&format!(
                    "tool result: {} {snippet}",
                    self.rt.visual_narration.tool
                ));
                self.state.action_text.clear();
                self.publish_state();
                if let Some(summary) = result
                    .get("summary")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                {
                    self.rt.visual_narration.done = true;
                    self.rt
                        .visual_narration
                        .queue_cue(plugin_summary_payload(summary));
                    if let Some((label, reply)) =
                        self.rt.visual_narration.take_ready_cue(self.rt.replying)
                    {
                        Log::write(&format!(
                            "{}: cue to Live: {label}",
                            self.rt.visual_narration.tool
                        ));
                        self.send_session(VoiceInput::ToolResponses {
                            responses: vec![reply],
                            screenshot: None,
                        });
                    }
                    return;
                }
                let tool = self.rt.visual_narration.tool.clone();
                self.rt.visual_narration = VisualNarration::default();
                let reply = when_idle_response(&call_id, &tool, result);
                self.send_session(VoiceInput::ToolResponses {
                    responses: vec![reply],
                    screenshot: None,
                });
            }
        }
    }
}

pub(super) fn when_idle_response(id: &str, name: &str, response: Value) -> ToolResponse {
    let mut map = Map::new();
    map.insert("id".to_owned(), json!(id));
    map.insert("name".to_owned(), json!(name));
    map.insert("scheduling".to_owned(), json!("WHEN_IDLE"));
    map.insert("response".to_owned(), response);
    map
}

fn plugin_summary_payload(summary: &str) -> Value {
    json!({
        "status": "ok",
        "message": PLUGIN_SUMMARY_MESSAGE,
        "say": summary,
    })
}
