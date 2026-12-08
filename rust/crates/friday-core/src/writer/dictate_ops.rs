use crate::talk::GestureEvent;

use super::service::WriterService;
use super::types::{
    CLARIFY_HINT, DICTATING_HINT, EDIT_IDLE_HINT, TRANSCRIBING_HINT, WriterError, WriterOutcome,
};

impl WriterService {
    pub fn dictate_started(&self) {
        self.update_editor(|e| {
            e.listening = true;
            e.transcribing = false;
            DICTATING_HINT.clone_into(&mut e.hint);
        });
    }

    pub fn dictate_discarded(&self) {
        self.update_editor(|e| {
            e.listening = false;
            e.transcribing = false;
            e.mic_level = 0.0;
            e.hint = if e.clarify_question.is_some() {
                CLARIFY_HINT.to_owned()
            } else {
                EDIT_IDLE_HINT.to_owned()
            };
        });
    }

    pub fn set_mic_level(&self, level: f32) {
        self.update_editor(|e| {
            e.mic_level = level.clamp(0.0, 1.0);
        });
    }

    pub async fn dictate_pcm_16k(
        &self,
        samples: &[f32],
        existing_draft: &str,
        guess_if_silent: bool,
    ) -> Result<WriterOutcome, WriterError> {
        self.update_editor(|e| {
            e.listening = false;
            e.transcribing = true;
            e.mic_level = 0.0;
            TRANSCRIBING_HINT.clone_into(&mut e.hint);
        });
        match self.deps.dictation.transcribe_pcm_16k(samples).await {
            Ok(raw) => {
                let text = raw.trim();
                if text.is_empty() && !guess_if_silent {
                    self.update_editor(|e| {
                        e.transcribing = false;
                        "No words heard. Try again.".clone_into(&mut e.hint);
                    });
                    return Err(WriterError::Speech("No words heard. Try again.".to_owned()));
                }
                let combined = [existing_draft.trim(), text]
                    .into_iter()
                    .filter(|part| !part.is_empty())
                    .collect::<Vec<_>>()
                    .join(" ");
                self.update_editor(|e| {
                    e.transcribing = false;
                    e.hint = if e.clarify_question.is_some() {
                        CLARIFY_HINT.to_owned()
                    } else {
                        EDIT_IDLE_HINT.to_owned()
                    };
                });
                self.submit_edit(&combined, !text.is_empty(), guess_if_silent)
                    .await
            }
            Err(err) => {
                self.update_editor(|e| {
                    e.transcribing = false;
                    e.hint = err.to_string();
                });
                Err(err)
            }
        }
    }

    pub async fn handle_gesture(
        &self,
        event: GestureEvent,
        current_draft: &str,
    ) -> Result<Option<WriterOutcome>, WriterError> {
        match event {
            GestureEvent::Edit => {
                let _ui = self.open_edit()?;
                Ok(None)
            }
            GestureEvent::SendEdit => self.send_edit(current_draft).await.map(Some),
            GestureEvent::DictationStarted => {
                self.dictate_started();
                Ok(None)
            }
            GestureEvent::DictationDiscarded => {
                self.dictate_discarded();
                Ok(None)
            }
            GestureEvent::DictationSubmitted
            | GestureEvent::Toggle
            | GestureEvent::HoldStarted
            | GestureEvent::HoldReleased
            | GestureEvent::HoldCancelled => Ok(None),
        }
    }
}
