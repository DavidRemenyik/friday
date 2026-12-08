pub(crate) mod types;

use std::sync::{Mutex, PoisonError};

use friday_core::settings::Settings;
use serde::{Deserialize, Serialize};

pub(crate) use types::{
    AgentPhase, Appearance, ChatLine, DropAction, DropChatKind, DropProject, EyeAvatar, EyeColor,
    FaceMood, FacePreferences, GlassPreferences, GlassStyle, IslandPromptItem, PromptKind,
    PromptReplyMode, RunningAgentJob,
};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors the exact TypeScript AppState wire contract"
)]
pub(crate) struct AppState {
    pub(crate) phase: AgentPhase,
    pub(crate) mic_level: f64,
    pub(crate) out_level: f64,
    pub(crate) caption: String,
    pub(crate) action_text: String,
    pub(crate) error_text: String,
    pub(crate) mic_closed: bool,
    pub(crate) wake_phrase: String,
    pub(crate) nudge: String,
    pub(crate) prompts: Vec<IslandPromptItem>,
    pub(crate) local_agent_prompts: Vec<IslandPromptItem>,
    pub(crate) running_agents: Vec<RunningAgentJob>,
    pub(crate) full_screen_video: bool,
    pub(crate) chat: Vec<ChatLine>,
    pub(crate) drop_chat_kind: Option<DropChatKind>,
    pub(crate) projects: Vec<DropProject>,
    pub(crate) drop_project_path: Option<String>,
    pub(crate) project_picker_open: bool,
    pub(crate) chat_replying: bool,
    pub(crate) chat_streaming: bool,
    pub(crate) chat_action: String,
    pub(crate) can_leave_prompt_unread: bool,
    pub(crate) face: FacePreferences,
    pub(crate) glass: GlassPreferences,
    pub(crate) appearance: Appearance,
}

impl Default for AppState {
    fn default() -> Self {
        Self {
            phase: AgentPhase::Idle,
            mic_level: 0.0,
            out_level: 0.0,
            caption: String::new(),
            action_text: String::new(),
            error_text: String::new(),
            mic_closed: false,
            wake_phrase: "Hey Friday".to_owned(),
            nudge: String::new(),
            prompts: Vec::new(),
            local_agent_prompts: Vec::new(),
            running_agents: Vec::new(),
            full_screen_video: false,
            chat: Vec::new(),
            drop_chat_kind: None,
            projects: Vec::new(),
            drop_project_path: None,
            project_picker_open: false,
            chat_replying: false,
            chat_streaming: false,
            chat_action: String::new(),
            can_leave_prompt_unread: false,
            face: FacePreferences::default(),
            glass: GlassPreferences::default(),
            appearance: Appearance::Dark,
        }
    }
}

impl AppState {
    pub(crate) fn from_settings(settings: &Settings) -> Self {
        let mut state = Self {
            wake_phrase: settings.wake_phrase(),
            ..Self::default()
        };
        if let Some(avatar) = settings
            .raw_string("friday.face.avatar")
            .as_deref()
            .and_then(EyeAvatar::parse)
        {
            state.face.avatar = avatar;
        }
        if let Some(color) = settings
            .raw_string("friday.face.color")
            .as_deref()
            .and_then(EyeColor::parse)
        {
            state.face.color = color;
        }
        if let Some(mood) = settings
            .raw_string("friday.face.mood")
            .as_deref()
            .and_then(FaceMood::parse)
        {
            state.face.mood = mood;
        }
        if let Some(style) = settings
            .raw_string("friday.glass.style")
            .as_deref()
            .and_then(GlassStyle::parse)
        {
            state.glass.style = style;
        }
        if let Some(clarity) = settings
            .raw_f64("friday.glass.clarity")
            .filter(|v| v.is_finite())
        {
            state.glass.clarity = clarity.clamp(0.0, 1.0);
        }
        if let Some(appearance) = settings
            .raw_string("friday.appearance")
            .as_deref()
            .and_then(Appearance::parse)
        {
            state.appearance = appearance;
        }
        if let Some(project) = settings.raw_string("friday.drop.project")
            && !project.trim().is_empty()
        {
            state.drop_project_path = Some(project);
        }
        state
    }

    pub(crate) fn has_active_notification_prompt(&self) -> bool {
        self.prompts
            .iter()
            .chain(self.local_agent_prompts.iter())
            .any(|p| p.kind == PromptKind::FridayQuestion)
            || self.prompts.iter().any(|p| {
                matches!(
                    p.kind,
                    PromptKind::AgentQuestion | PromptKind::AgentFinished
                )
            })
    }
}

#[derive(Debug)]
pub(crate) struct AppStateStore {
    inner: Mutex<AppState>,
}

impl AppStateStore {
    pub(crate) fn new(initial: AppState) -> Self {
        Self {
            inner: Mutex::new(initial),
        }
    }

    pub(crate) fn snapshot(&self) -> AppState {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }

    pub(crate) fn update(&self, mutate: impl FnOnce(&mut AppState)) -> AppState {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        mutate(&mut guard);
        guard.clone()
    }
}

#[cfg(test)]
mod tests;
