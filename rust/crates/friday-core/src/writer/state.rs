use std::time::Instant;

use super::types::{
    CLARIFY_HINT, ClarifyMessage, ClarifyTurn, EditBarWords, UiRect, WriterMode, WriterRequest,
    WriterTarget, WriterUiSnapshot,
};

#[derive(Debug, Clone)]
pub(super) struct ActiveEditor {
    pub(super) target: WriterTarget,
    pub(super) instruction: Option<String>,
    pub(super) dictated: bool,
    pub(super) clarifications: Vec<ClarifyTurn>,
    pub(super) clarify_messages: Vec<ClarifyMessage>,
    pub(super) clarify_question: Option<String>,
    pub(super) hint: String,
    pub(super) listening: bool,
    pub(super) transcribing: bool,
    pub(super) mic_level: f32,
}

#[derive(Debug, Default)]
pub(super) struct WriterState {
    pub(super) generation: u64,
    pub(super) busy: bool,
    pub(super) notice: String,
    pub(super) last_words: Option<EditBarWords>,
    pub(super) editor: Option<ActiveEditor>,
    pub(super) ui: WriterUiSnapshot,
    pub(super) last_key_at: Option<Instant>,
}

pub(super) fn mode_from_editor(editor: &ActiveEditor) -> WriterMode {
    WriterMode::Edit {
        hint: editor.hint.clone(),
        listening: editor.listening,
        transcribing: editor.transcribing,
        mic_level: editor.mic_level,
        clarify_messages: editor.clarify_messages.clone(),
        clarify_question: editor.clarify_question.clone(),
    }
}

pub(super) fn build_clarify_editor(request: &WriterRequest, question: String) -> ActiveEditor {
    let mut messages = Vec::new();
    if let Some(inst) = &request.instruction
        && !inst.is_empty()
    {
        messages.push(ClarifyMessage {
            from_user: true,
            text: inst.clone(),
        });
    }
    for turn in &request.clarifications {
        messages.push(ClarifyMessage {
            from_user: false,
            text: turn.question.clone(),
        });
        messages.push(ClarifyMessage {
            from_user: true,
            text: turn.answer.clone(),
        });
    }
    ActiveEditor {
        target: request.target.clone(),
        instruction: request.instruction.clone(),
        dictated: request.dictated,
        clarifications: request.clarifications.clone(),
        clarify_messages: messages,
        clarify_question: Some(question),
        hint: CLARIFY_HINT.to_owned(),
        listening: false,
        transcribing: false,
        mic_level: 0.0,
    }
}

pub(super) fn apply_status(state: &mut WriterState, text: String, anchor: Option<UiRect>) {
    state.notice.clone_from(&text);
    state.ui.mode = WriterMode::Status { text };
    state.ui.anchor = anchor;
}
