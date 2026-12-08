use super::state::OnboardingState;
use super::types::{OnboardingStage, TutorialStep};

impl OnboardingState {
    pub fn trigger_out_of_turn_shortcut_guard(&mut self) {
        self.out_of_turn_notice =
            Some("sorry, let me finish the tour first. you can send this right after!".to_owned());
    }

    pub fn note_gesture(&mut self, gesture_id: &str) -> bool {
        let OnboardingStage::Tutorial(step) = self.stage else {
            return false;
        };
        if step.expected_gesture() == Some(gesture_id) {
            self.completed_tutorial_steps.insert(step);
            self.out_of_turn_notice = None;
            true
        } else {
            self.trigger_out_of_turn_shortcut_guard();
            false
        }
    }

    pub fn trigger_text_mode_double_tap(&mut self) -> bool {
        if self.stage == OnboardingStage::Tutorial(TutorialStep::TextMode) {
            self.completed_tutorial_steps.insert(TutorialStep::TextMode);
            true
        } else {
            false
        }
    }

    pub fn note_mic_level(&mut self, level: f32) {
        if self.mic_levels_history.len() >= 18 {
            self.mic_levels_history.remove(0);
        }
        self.mic_levels_history.push(level);
        self.mic_level = level;
        if level > 0.24 {
            self.mic_speech_run = self.mic_speech_run.saturating_add(1);
        } else {
            self.mic_speech_run = self.mic_speech_run.saturating_sub(1);
        }
        if self.mic_speech_run >= 15 && !self.mic_confirmed {
            self.mic_confirmed = true;
            self.completed_tutorial_steps.insert(TutorialStep::MicCheck);
        }
    }

    pub fn note_voice_hello(&mut self, _heard: &str, reply: &str) {
        let trimmed = reply.trim();
        if trimmed.is_empty() {
            return;
        }
        trimmed.clone_into(&mut self.voice_hello_reply);
        "done".clone_into(&mut self.voice_hello_state);
        self.completed_tutorial_steps
            .insert(TutorialStep::VoiceHello);
    }

    pub fn await_voice_hello(&mut self) {
        if !self.can_talk {
            "I can't answer yet. Sign in or turn on local models first."
                .clone_into(&mut self.voice_hello_reply);
            "done".clone_into(&mut self.voice_hello_state);
            self.completed_tutorial_steps
                .insert(TutorialStep::VoiceHello);
            return;
        }
        "thinking".clone_into(&mut self.voice_hello_state);
    }
}
