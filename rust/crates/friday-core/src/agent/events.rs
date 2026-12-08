use std::sync::Arc;

use tokio::time::Instant;

use crate::log::Log;
use crate::voice::{VoiceEvent, VoiceInput};

use super::actor::AgentActor;
use super::narration::VisualNarration;
use super::talk_key::DRAWING_NOTE;
use super::types::{
    AgentNotice, AgentPhase, CAPTION_LIMIT, PASSIVE_RECALL_MIN_CHARS, PASSIVE_RECALL_TURN_LIMIT,
    suffix_chars,
};

impl AgentActor {
    pub(super) async fn handle_voice_event(&mut self, event: VoiceEvent) {
        match event {
            VoiceEvent::Ready { resumed } => self.on_ready(resumed),
            VoiceEvent::Audio(pcm) => self.on_audio(&pcm),
            VoiceEvent::InputText(text) => {
                if let Some(svc) = &self.deps.services {
                    svc.note_user_turn();
                }
                self.rt.heard.push_str(&text);
                self.last_activity_at = Instant::now();
                self.state.caption = suffix_chars(&self.rt.heard, CAPTION_LIMIT);
                if self.rt.tool_work.is_none() && self.state.phase != AgentPhase::Thinking {
                    self.state.phase = AgentPhase::Listening;
                }
                self.publish_state();
            }
            VoiceEvent::OutputText(text) => {
                self.rt.said.push_str(&text);
                self.rt.spoken_aloud.push_str(&text);
                self.rt.visual_narration.note_output_text();
                self.state.caption = suffix_chars(&self.rt.said, CAPTION_LIMIT);
                self.publish_state();
            }
            VoiceEvent::UserStoppedSpeaking => {
                if self.state.phase == AgentPhase::Listening {
                    self.state.phase = AgentPhase::Thinking;
                    self.publish_state();
                }
                let cue = self.rt.heard.trim();
                if cue.chars().count() >= PASSIVE_RECALL_MIN_CHARS {
                    let recalled = self.deps.memory.passive_recall(
                        cue,
                        &mut self.rt.recalled_ids,
                        PASSIVE_RECALL_TURN_LIMIT,
                        None,
                    );
                    if !recalled.is_empty() {
                        self.send_session(VoiceInput::Context(recalled));
                    }
                }
            }
            VoiceEvent::Interrupted => self.on_interrupted(),
            VoiceEvent::TurnComplete => self.on_turn_complete().await,
            VoiceEvent::ToolCalls(calls) => {
                self.last_activity_at = Instant::now();
                self.run_tools(calls);
            }
            VoiceEvent::ToolCallsCancelled(_) => {
                Log::write("live: the cloud cancelled the running tool calls");
                self.cancel_tools();
            }
            VoiceEvent::Searched(queries) => {
                self.last_activity_at = Instant::now();
                Log::write(&format!("live: searched {}", queries.join(", ")));
                self.rt.web_search_queries.extend(queries);
                if !self
                    .rt
                    .actions
                    .iter()
                    .any(|item| item == "Searched the web")
                {
                    self.rt.actions.push("Searched the web".to_owned());
                }
            }
            VoiceEvent::Reconnecting => {
                self.state.phase = AgentPhase::Connecting;
                self.publish_state();
            }
            VoiceEvent::Closed(reason) => {
                self.fail(&reason.to_string()).await;
            }
        }
    }

    fn on_ready(&mut self, resumed: bool) {
        if !self.rt.key.capturing_drawing {
            let end_held = self.rt.key.pending_stream_end
                || (self.rt.key.push_to_talk
                    && !self.rt.key.key_held
                    && (!self.rt.key.pending_audio.is_empty()
                        || self.rt.key.pending_drawing.is_some()));
            if let Some(marked) = self.rt.key.pending_drawing.take() {
                self.flush_pending_audio();
                self.send_session(VoiceInput::Image {
                    jpeg: marked,
                    note: DRAWING_NOTE.to_owned(),
                });
            } else if !resumed {
                self.send_screen();
            }
            if end_held {
                self.finish_held_speech();
            } else {
                self.flush_pending_audio();
            }
        }
        if self.rt.tool_work.is_none() {
            self.state.phase = AgentPhase::Listening;
            self.publish_state();
        }
        if let Some(prompt) = self.onboarding_greeting.take() {
            self.send_session(VoiceInput::Text(prompt));
        }
        self.emit_notice(AgentNotice::Ready { resumed });
    }

    fn on_audio(&mut self, pcm: &[u8]) {
        self.rt.audio_bytes_received = self.rt.audio_bytes_received.saturating_add(pcm.len());
        self.last_activity_at = Instant::now();
        if !self.rt.replying {
            self.rt.replying = true;
            self.log_reply_timing();
        }
        if let Some((since, dropped)) = self.rt.talked_over_at {
            let ms = Instant::now().saturating_duration_since(since).as_millis();
            if !self.rt.cut_off {
                Log::write(&format!(
                    "agent: her audio plays again {ms} ms after you talked over her"
                ));
                self.rt.talked_over_at = None;
            } else if !dropped {
                Log::write(&format!(
                    "agent: her audio {ms} ms after you talked over her is dropped"
                ));
                self.rt.talked_over_at = Some((since, true));
            }
        }
        if self.rt.cut_off {
            return;
        }
        if !self.config.headless {
            self.deps.audio.play(pcm);
        }
        if self.rt.tool_work.is_none() {
            self.state.phase = AgentPhase::Speaking;
            self.publish_state();
        }
    }

    fn on_interrupted(&mut self) {
        self.stop_plugins_async("you started talking");
        self.rt.visual_narration = VisualNarration::default();
        self.rt.replying = false;
        self.rt.cut_off = false;
        self.deps.audio.flush_playback();
        self.playback_notify.notify_waiters();
        if self.rt.tool_work.is_none() {
            self.state.phase = AgentPhase::Listening;
            self.publish_state();
        }
    }

    async fn on_turn_complete(&mut self) {
        self.rt.replying = false;
        self.rt.cut_off = false;
        if !self.deps.audio.is_playing() {
            self.forget_spoken_aloud();
        }
        let awaiting_reply_after_tool = self.rt.said.is_empty()
            && self
                .rt
                .actions
                .iter()
                .any(|action| action != "Searched the web");
        if self.rt.tool_work.is_none() && !awaiting_reply_after_tool {
            self.record_exchange(false);
            self.flush_notes();
            if self.config.headless || !self.deps.audio.is_playing() {
                self.playback_finished().await;
            }
        }
        if let Some((label, reply)) = self.rt.visual_narration.on_turn_complete(self.rt.replying) {
            Log::write(&format!(
                "{}: cue to Live: {label}",
                self.rt.visual_narration.tool
            ));
            self.send_session(VoiceInput::ToolResponses {
                responses: vec![reply],
                screenshot: None,
            });
        }
    }

    pub(super) fn send_screen(&mut self) {
        let wants = self
            .session
            .as_ref()
            .is_some_and(|s| s.is_ready() && s.wants_automatic_frames());
        if self.rt.key.capturing_drawing || !wants {
            return;
        }
        if let Some(handle) = self.rt.frames_task.take() {
            handle.abort();
        }
        self.rt.frames_generation = self.rt.frames_generation.saturating_add(1);
        let generation = self.rt.frames_generation;
        let screen = Arc::clone(&self.deps.screen);
        let tx = self.ch.screen_tx.clone();
        let task = tokio::spawn(async move {
            if let Some(jpeg) = screen.capture(1280, 0.6).await {
                let _sent = tx.send((generation, jpeg)).await;
            }
        });
        self.rt.frames_task = Some(task.abort_handle());
    }

    pub(super) fn send_session(&self, input: VoiceInput) {
        if let Some(session) = &self.session
            && let Err(err) = session.send(input)
        {
            Log::write(&format!("agent: send to voice session failed: {err}"));
        }
    }

    pub(super) fn stop_plugins_async(&self, reason: &'static str) {
        if let Some(plugins) = &self.deps.plugins {
            let plugins = Arc::clone(plugins);
            tokio::task::spawn_blocking(move || plugins.stop(reason));
        }
    }

    pub(super) fn publish_state(&self) {
        let _prev = self.state_tx.send_replace(self.state.clone());
    }

    pub(super) fn emit_notice(&self, notice: AgentNotice) {
        let _receivers = self.notices_tx.send(notice);
    }
}
