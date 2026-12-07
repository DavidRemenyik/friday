use std::sync::{Arc, PoisonError};
use std::time::Duration;

use tokio::time::Instant;

use crate::log::Log;
use crate::voice::latency::{Milliseconds, Phase, PhaseKind, Timestamp, Turn, TurnDetails, new_id};

use super::actor::AgentActor;
use super::narration::VisualNarration;
use super::talk_over::{MicStats, TalkOverListener, WhileSpeaking};
use super::types::{AgentMetrics, AgentNotice, AgentPhase, ERROR_RESET_DELAY};

impl AgentActor {
    pub(super) async fn end(&mut self, reason: &str) {
        let Some(mut session) = self.session.take() else {
            return;
        };
        self.onboarding_greeting = None;
        self.record_exchange(true);
        Log::write(&format!("agent: conversation ended: {reason}"));
        if let Some(handle) = self.rt.frames_task.take() {
            handle.abort();
        }
        self.rt.frames_generation = self.rt.frames_generation.saturating_add(1);
        if let Some(handle) = self.rt.tool_work.take() {
            handle.abort();
        }
        self.rt.tool_generation = self.rt.tool_generation.saturating_add(1);
        if let Some(handle) = self.rt.talk_over_task.take() {
            handle.abort();
        }
        if let Some(since) = self.rt.mic.running_since {
            let secs = Instant::now().saturating_duration_since(since).as_secs();
            Log::write(&format!(
                "audio: microphone gave {} chunks in {secs} s, {} silent, loudest {:.2}",
                self.rt.mic.chunks, self.rt.mic.silent, self.rt.mic.loudest
            ));
        }
        self.rt.mic = MicStats::default();
        self.deps.audio.stop();
        self.playback_notify.notify_waiters();
        self.rt.audio_started = false;
        session.close().await;
        self.state.phase = AgentPhase::Idle;
        self.state.caption.clear();
        self.state.action_text.clear();
        self.state.mic_level = 0.0;
        self.state.out_level = 0.0;
        self.state.mic_closed = false;
        self.rt.last_input_at = None;
        self.rt.timed_input_at = None;
        self.rt.replying = false;
        self.rt.pending_notes.clear();
        self.rt.key.reset_for_session();
        self.rt.visual_narration = VisualNarration::default();
        self.rt.end_requested = false;
        self.rt.cut_off = false;
        self.rt.talked_over_at = None;
        self.rt.checking_talk_over = false;
        self.forget_spoken_aloud();
        let finished = std::mem::take(&mut self.rt.transcript);
        self.rt.recalled_ids.clear();
        if !finished.is_empty()
            && let Some(model) = &self.deps.memory_model
        {
            let memory = Arc::clone(&self.deps.memory);
            let model = Arc::clone(model);
            let transcript = finished.join("\n");
            self.background.spawn(async move {
                memory.consolidate(model.as_ref(), &transcript).await;
            });
        }
        self.publish_state();
        self.emit_notice(AgentNotice::Ended(reason.to_owned()));
        if !self.config.headless && self.deps.settings.wake_word() {
            let _wake = self.deps.audio.start_wake();
        }
    }

    pub(super) async fn stop_everything(&mut self) {
        Log::write("agent: stop everything");
        self.stop_plugins_async("stop everything");
        self.end("stop everything").await;
    }

    pub(super) async fn fail(&mut self, reason: &str) {
        Log::write(&format!("agent: failed: {reason}"));
        self.end(&format!("error: {reason}")).await;
        self.enter_error(reason);
    }

    pub(super) fn fail_sync(&mut self, reason: &str) {
        Log::write(&format!("agent: failed: {reason}"));
        self.enter_error(reason);
    }

    fn enter_error(&mut self, reason: &str) {
        reason.clone_into(&mut self.state.error_text);
        self.state.phase = AgentPhase::Error;
        self.publish_state();
        self.emit_notice(AgentNotice::Failed(reason.to_owned()));
        self.error_reset_at = Some(Instant::now() + ERROR_RESET_DELAY);
    }

    pub(super) async fn check_idle(&mut self) {
        let Some(idle_timeout) = self.config.idle_timeout else {
            return;
        };
        if self.session.is_none()
            || self.state.phase != AgentPhase::Listening
            || self.rt.tool_work.is_some()
            || self.deps.audio.is_playing()
            || self.rt.key.key_held
        {
            return;
        }
        if Instant::now().saturating_duration_since(self.last_activity_at) > idle_timeout {
            let reason = format!("nobody talked for {} s", idle_timeout.as_secs());
            self.end(&reason).await;
        }
    }

    pub(super) fn record_exchange(&mut self, ending: bool) {
        let user = std::mem::take(&mut self.rt.heard);
        let assistant = std::mem::take(&mut self.rt.said);
        let taken = std::mem::take(&mut self.rt.actions);
        if user.is_empty() && assistant.is_empty() && taken.is_empty() {
            return;
        }
        if !assistant.trim().is_empty() {
            self.rt.noise_turns = 0;
        }
        let joined_actions = taken.join("; ");
        self.rt.transcript.push(format!("User: {user}"));
        if !taken.is_empty() {
            self.rt
                .transcript
                .push(format!("Actions: {joined_actions}"));
        }
        self.rt.transcript.push(format!("Friday: {assistant}"));
        let actions_text = if taken.is_empty() {
            String::new()
        } else {
            format!(" | actions={joined_actions}")
        };
        let suffix = if ending {
            " (last before the conversation ended)"
        } else {
            ""
        };
        Log::write(&format!(
            "exchange{suffix}: user={user}{actions_text} | friday={assistant}"
        ));
        if let Some(model) = &self.deps.memory_model {
            let memory = Arc::clone(&self.deps.memory);
            let model = Arc::clone(model);
            let u = user.clone();
            let a = assistant.clone();
            self.background.spawn(async move {
                memory.learn(model.as_ref(), &u, &a, &taken).await;
            });
        }
        self.emit_notice(AgentNotice::Exchange { user, assistant });
    }

    pub(super) async fn playback_finished(&mut self) {
        self.log_while_speaking("she finished");
        self.forget_spoken_aloud();
        self.playback_notify.notify_waiters();
        if self.rt.end_requested {
            self.end("Friday ended it (end_conversation)").await;
        } else if matches!(
            self.state.phase,
            AgentPhase::Speaking | AgentPhase::Thinking
        ) {
            self.state.phase = AgentPhase::Listening;
            self.publish_state();
        }
    }

    pub(super) fn log_reply_timing(&mut self) {
        let Some(input) = self.rt.last_input_at else {
            return;
        };
        if self.rt.timed_input_at == Some(input) {
            return;
        }
        self.rt.timed_input_at = Some(input);
        let elapsed_ms = Instant::now().saturating_duration_since(input).as_millis();
        let total = u64::try_from(elapsed_ms).unwrap_or(u64::MAX);
        let tool_ms = u64::try_from(self.rt.tool_time.as_millis()).unwrap_or(u64::MAX);
        Log::write(&format!(
            "timing: Friday's first sound came {total} ms after it last heard you ({tool_ms} ms of that in tools)"
        ));
        if let Some(tracker) = &self.deps.latency
            && let (Ok(turn_id), Ok(phase_id)) = (new_id(), new_id())
        {
            let total_i64 = i64::try_from(total).unwrap_or(i64::MAX);
            let turn = Turn::new(
                turn_id,
                Timestamp::from(chrono::Utc::now()),
                TurnDetails {
                    mode: "cloud".to_owned(),
                    model: self.deps.session_factory.live_model_name(),
                    total: Milliseconds(total_i64),
                    phases: vec![Phase::new(
                        phase_id,
                        PhaseKind::Cloud,
                        Milliseconds(0),
                        Milliseconds(total_i64),
                    )],
                },
            );
            let mut guard = tracker.lock().unwrap_or_else(PoisonError::into_inner);
            if let Err(err) = guard.record(turn) {
                Log::write(&format!("latency: record failed: {err}"));
            }
        }
        self.rt.tool_time = Duration::ZERO;
        self.emit_notice(AgentNotice::FirstSound {
            milliseconds: total,
        });
    }

    pub(super) fn speaking_aloud(&self) -> bool {
        self.deps.audio.is_playing() || (self.rt.replying && !self.rt.cut_off)
    }

    pub(super) fn forget_spoken_aloud(&mut self) {
        self.rt.spoken_aloud.clear();
        self.rt.talk_over = TalkOverListener::default();
    }

    pub(super) fn log_while_speaking(&mut self, ending: &str) {
        Log::write(&format!(
            "audio: while Friday spoke ({ending}): microphone loudest {:.2} raw, {:.2} after echo cancelling, {} chunks loud enough for speech",
            self.rt.while_speaking.raw,
            self.rt.while_speaking.cleaned,
            self.rt.while_speaking.speech
        ));
        self.rt.while_speaking = WhileSpeaking::default();
    }

    pub(super) fn metrics(&self) -> AgentMetrics {
        AgentMetrics {
            is_active: self.session.is_some(),
            is_session_ready: self.session.as_ref().is_some_and(|s| s.is_ready()),
            audio_bytes_received: self.rt.audio_bytes_received,
            frames_sent: self.rt.frames_sent,
            web_search_queries: self.rt.web_search_queries.clone(),
            tools_run: self.rt.tools_run.clone(),
            noise_turns: self.rt.noise_turns,
            push_to_talk: self.rt.key.push_to_talk,
            narration_active: self.rt.visual_narration.active(),
        }
    }
}
