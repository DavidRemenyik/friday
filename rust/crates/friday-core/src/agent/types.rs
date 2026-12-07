use std::time::Duration;

use friday_setup::platform::Platform;
use serde::{Deserialize, Serialize};
use tokio::sync::oneshot;

use crate::settings::SpeechEngine;
use crate::talk::{GestureEvent, WakeMatch};

pub const DEFAULT_IDLE_TIMEOUT: Duration = Duration::from_secs(30);
pub const ERROR_RESET_DELAY: Duration = Duration::from_secs(6);
pub const NOISE_LIMIT: u32 = 3;
pub(super) const CAPTION_LIMIT: usize = 120;
pub(super) const PASSIVE_RECALL_MIN_CHARS: usize = 6;
pub(super) const PASSIVE_RECALL_TURN_LIMIT: usize = 3;
pub(super) const PASSIVE_RECALL_START_LIMIT: usize = 2;
pub(super) const SPEECH_FRAME_QUIET_GAP: Duration = Duration::from_secs(3);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AgentPhase {
    #[default]
    Idle,
    Connecting,
    Listening,
    Thinking,
    Speaking,
    Acting,
    Error,
}

#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentState {
    pub phase: AgentPhase,
    pub mic_level: f32,
    pub out_level: f32,
    pub caption: String,
    pub action_text: String,
    pub error_text: String,
    pub mic_closed: bool,
    pub nudge: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AgentNotice {
    Ready { resumed: bool },
    Exchange { user: String, assistant: String },
    FirstSound { milliseconds: u64 },
    Ended(String),
    Failed(String),
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
#[expect(
    clippy::struct_excessive_bools,
    reason = "diagnostic snapshot of independent agent state flags"
)]
pub struct AgentMetrics {
    pub is_active: bool,
    pub is_session_ready: bool,
    pub audio_bytes_received: usize,
    pub frames_sent: usize,
    pub web_search_queries: Vec<String>,
    pub tools_run: Vec<String>,
    pub noise_turns: u32,
    pub push_to_talk: bool,
    pub narration_active: bool,
}

#[derive(Debug, Clone)]
pub struct AgentConfig {
    pub headless: bool,
    pub platform: Platform,
    pub idle_timeout: Option<Duration>,
    pub speech_engine: SpeechEngine,
    pub agents_addon: bool,
    pub omo_installed: bool,
    pub onboarding_note: Option<String>,
    pub onboarding_greeting: Option<String>,
}

impl AgentConfig {
    pub fn headless(platform: Platform) -> Self {
        Self {
            headless: true,
            platform,
            idle_timeout: None,
            speech_engine: SpeechEngine::Parakeet,
            agents_addon: true,
            omo_installed: true,
            onboarding_note: None,
            onboarding_greeting: None,
        }
    }

    pub fn interactive(platform: Platform) -> Self {
        Self {
            headless: false,
            idle_timeout: Some(DEFAULT_IDLE_TIMEOUT),
            ..Self::headless(platform)
        }
    }
}

#[derive(Debug)]
pub(super) enum AgentCommand {
    Start,
    Say(String),
    Notify(String),
    SendAudio(Vec<u8>),
    FeedMicrophone { pcm: Vec<u8>, level: f32 },
    RawMicLevel(f32),
    OutputLevel(f32),
    PlaybackFinished,
    Toggle,
    Gesture(GestureEvent),
    Wake(WakeMatch),
    Woke(Vec<u8>),
    TalkKeyDown,
    TalkKeyUp { held: bool },
    TalkKeyCancelled,
    End(String),
    StopEverything,
    DropConnection,
    SetIdleTimeout(Option<Duration>),
    Metrics(oneshot::Sender<AgentMetrics>),
    Settle(oneshot::Sender<()>),
    Shutdown(oneshot::Sender<()>),
}

pub(super) fn suffix_chars(text: &str, max_chars: usize) -> String {
    let count = text.chars().count();
    if count <= max_chars {
        return text.to_owned();
    }
    text.chars().skip(count.saturating_sub(max_chars)).collect()
}
