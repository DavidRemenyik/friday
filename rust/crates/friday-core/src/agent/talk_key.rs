use std::time::Duration;

use tokio::time::Instant;

use crate::log::Log;
use crate::talk::{GestureEvent, WakeMatch};
use crate::voice::VoiceInput;

use super::actor::AgentActor;
use super::narration::VisualNarration;
use super::ports::f32_to_pcm_le16;
use super::types::AgentPhase;

pub const HOLD_THRESHOLD: Duration = Duration::from_millis(400);
pub const PENDING_AUDIO_LIMIT: usize = 16_000 * 2 * 10;
pub const WAKE_PREROLL: usize = 16_000 * 2 * 5 / 2;
pub const KEY_PREROLL: usize = 16_000 * 2 * 9 / 10;
pub const DRAWING_NOTE: &str = "[user drawing] The user drew on this screen while speaking. Look directly at the bright blue hand-drawn mark and answer about what they drew on, pointed at, underlined, or surrounded.";

#[derive(Debug, Default)]
#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors Swift HeldKey state fields"
)]
pub(super) struct HeldKey {
    pub(super) push_to_talk: bool,
    pub(super) key_held: bool,
    pub(super) key_pressed_at: Option<Instant>,
    pub(super) active_at_press: bool,
    pub(super) pending_audio: Vec<u8>,
    pub(super) pending_drawing: Option<Vec<u8>>,
    pub(super) capturing_drawing: bool,
    pub(super) pending_stream_end: bool,
}

impl HeldKey {
    pub(super) const fn holds_turns(&self) -> bool {
        self.push_to_talk || (self.key_held && !self.active_at_press)
    }

    pub(super) const fn mic_open(&self) -> bool {
        !self.push_to_talk || self.key_held
    }

    pub(super) fn reset_for_session(&mut self) {
        self.push_to_talk = false;
        self.pending_audio.clear();
        self.pending_drawing = None;
        self.capturing_drawing = false;
        self.pending_stream_end = false;
    }
}

impl AgentActor {
    pub(super) async fn handle_gesture(&mut self, event: GestureEvent) {
        match event {
            GestureEvent::Toggle => self.toggle().await,
            GestureEvent::HoldStarted => self.talk_key_down(),
            GestureEvent::HoldReleased => self.talk_key_up(true).await,
            GestureEvent::HoldCancelled => self.talk_key_cancelled().await,
            GestureEvent::Edit
            | GestureEvent::SendEdit
            | GestureEvent::DictationStarted
            | GestureEvent::DictationSubmitted
            | GestureEvent::DictationDiscarded => {}
        }
    }

    pub(super) fn handle_wake(&mut self, wake: &WakeMatch) {
        let preroll = f32_to_pcm_le16(&wake.preroll);
        self.woke(preroll);
    }

    pub(super) fn woke(&mut self, preroll: Vec<u8>) {
        if self.session.is_some() {
            return;
        }
        let mut combined = if preroll.is_empty() {
            std::mem::take(&mut self.rt.recent_audio)
        } else {
            preroll
        };
        if combined.len() > WAKE_PREROLL {
            let excess = combined.len().saturating_sub(WAKE_PREROLL);
            combined.drain(..excess);
        }
        self.start();
        if self.session.is_some() {
            self.rt.key.pending_audio = combined;
        }
    }

    pub(super) async fn toggle(&mut self) {
        if self.session.is_some() {
            self.end("you closed it").await;
        } else {
            self.start();
        }
    }

    pub(super) fn show_microphone(&mut self) {
        self.state.mic_closed = self.session.is_some() && !self.rt.key.mic_open();
        self.publish_state();
    }

    pub(super) fn sync_holds_turns(&self) {
        if let Some(session) = &self.session {
            session.set_holds_turns(self.rt.key.holds_turns());
        }
    }

    pub(super) fn talk_key_down(&mut self) {
        if self.rt.key.key_held {
            return;
        }
        self.stop_plugins_async("you started talking");
        self.rt.key.key_held = true;
        self.rt.key.pending_stream_end = false;
        let now = Instant::now();
        self.rt.key.key_pressed_at = Some(now);
        self.rt.key.active_at_press = self.session.is_some();
        self.last_activity_at = now;
        self.rt.noise_turns = 0;
        let start_idx = self.rt.recent_audio.len().saturating_sub(KEY_PREROLL);
        let preroll = self
            .rt
            .recent_audio
            .get(start_idx..)
            .map(<[u8]>::to_vec)
            .unwrap_or_default();
        self.rt.recent_audio.clear();
        if self.session.is_none() {
            self.start();
            if self.session.is_some() {
                self.rt.key.pending_audio = preroll;
            }
        } else {
            self.rt.visual_narration = VisualNarration::default();
            if self.rt.key.push_to_talk {
                if self.rt.replying {
                    self.deps.audio.flush_playback();
                    self.playback_notify.notify_waiters();
                    self.rt.cut_off = true;
                    self.state.phase = AgentPhase::Listening;
                }
                if !preroll.is_empty() {
                    self.stream(preroll, 0.0);
                }
            }
            self.sync_holds_turns();
        }
        self.show_microphone();
    }

    pub(super) async fn talk_key_up(&mut self, held_flag: bool) {
        let Some(pressed_at) = self.rt.key.key_pressed_at.take() else {
            return;
        };
        if !self.rt.key.key_held {
            return;
        }
        self.rt.key.key_held = false;
        let held =
            held_flag || Instant::now().saturating_duration_since(pressed_at) >= HOLD_THRESHOLD;
        if !self.rt.key.active_at_press {
            if self.session.is_some() {
                self.rt.key.push_to_talk = true;
                self.sync_holds_turns();
                Log::write("agent: hold-to-talk conversation (started by holding the key)");
                self.finish_held_speech();
            }
        } else if !held {
            self.end("you closed it").await;
        } else if self.rt.key.push_to_talk {
            self.finish_held_speech();
        }
        self.show_microphone();
    }

    pub(super) async fn talk_key_cancelled(&mut self) {
        if !self.rt.key.key_held {
            return;
        }
        self.rt.key.key_held = false;
        self.rt.key.key_pressed_at = None;
        if self.rt.key.active_at_press {
            self.sync_holds_turns();
        } else {
            self.end("the talk key was part of a shortcut").await;
        }
        self.show_microphone();
    }

    pub(super) fn finish_held_speech(&mut self) {
        let Some(session) = &self.session else {
            self.rt.key.pending_stream_end = false;
            return;
        };
        if !session.is_ready() {
            self.rt.key.pending_stream_end = true;
            return;
        }
        self.rt.key.pending_stream_end = false;
        self.flush_pending_audio();
        self.send_session(VoiceInput::EndAudioStream);
        Log::write("agent: talk key released");
    }

    pub(super) fn flush_pending_audio(&mut self) {
        let ready = self.session.as_ref().is_some_and(|s| s.is_ready());
        if !ready || self.rt.key.pending_audio.is_empty() {
            return;
        }
        let pending = std::mem::take(&mut self.rt.key.pending_audio);
        self.send_session(VoiceInput::Audio(pending));
    }
}
