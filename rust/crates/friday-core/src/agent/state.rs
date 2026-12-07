use std::collections::HashSet;
use std::time::Duration;

use tokio::sync::mpsc;
use tokio::task::AbortHandle;
use tokio::time::Instant;

use super::narration::{NarrationUpdate, VisualNarration};
use super::talk_key::HeldKey;
use super::talk_over::{MicStats, TalkOverListener, TalkOverResult, WhileSpeaking};
use super::tool_runner::ToolBatchOutcome;

pub(super) struct ActorChannels {
    pub(super) screen_tx: mpsc::Sender<(u64, Vec<u8>)>,
    pub(super) screen_rx: mpsc::Receiver<(u64, Vec<u8>)>,
    pub(super) tool_result_tx: mpsc::Sender<ToolBatchOutcome>,
    pub(super) tool_result_rx: mpsc::Receiver<ToolBatchOutcome>,
    pub(super) action_tx: mpsc::Sender<(u64, String)>,
    pub(super) action_rx: mpsc::Receiver<(u64, String)>,
    pub(super) narration_tx: mpsc::Sender<NarrationUpdate>,
    pub(super) narration_rx: mpsc::Receiver<NarrationUpdate>,
    pub(super) talk_over_tx: mpsc::Sender<TalkOverResult>,
    pub(super) talk_over_rx: mpsc::Receiver<TalkOverResult>,
}

impl ActorChannels {
    pub(super) fn new() -> Self {
        let (screen_tx, screen_rx) = mpsc::channel(8);
        let (tool_result_tx, tool_result_rx) = mpsc::channel(8);
        let (action_tx, action_rx) = mpsc::channel(32);
        let (narration_tx, narration_rx) = mpsc::channel(32);
        let (talk_over_tx, talk_over_rx) = mpsc::channel(8);
        Self {
            screen_tx,
            screen_rx,
            tool_result_tx,
            tool_result_rx,
            action_tx,
            action_rx,
            narration_tx,
            narration_rx,
            talk_over_tx,
            talk_over_rx,
        }
    }
}

#[derive(Default)]
#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors Swift Agent turn and session runtime state"
)]
pub(super) struct RuntimeState {
    pub(super) audio_bytes_received: usize,
    pub(super) frames_sent: usize,
    pub(super) web_search_queries: Vec<String>,
    pub(super) tools_run: Vec<String>,
    pub(super) audio_started: bool,
    pub(super) mic: MicStats,
    pub(super) while_speaking: WhileSpeaking,
    pub(super) frames_task: Option<AbortHandle>,
    pub(super) frames_generation: u64,
    pub(super) tool_work: Option<AbortHandle>,
    pub(super) tool_generation: u64,
    pub(super) talk_over_task: Option<AbortHandle>,
    pub(super) heard: String,
    pub(super) said: String,
    pub(super) spoken_aloud: String,
    pub(super) talk_over: TalkOverListener,
    pub(super) checking_talk_over: bool,
    pub(super) talked_over_at: Option<(Instant, bool)>,
    pub(super) actions: Vec<String>,
    pub(super) transcript: Vec<String>,
    pub(super) recalled_ids: HashSet<String>,
    pub(super) end_requested: bool,
    pub(super) key: HeldKey,
    pub(super) visual_narration: VisualNarration,
    pub(super) cut_off: bool,
    pub(super) last_input_at: Option<Instant>,
    pub(super) timed_input_at: Option<Instant>,
    pub(super) replying: bool,
    pub(super) pending_notes: Vec<String>,
    pub(super) tool_time: Duration,
    pub(super) recent_audio: Vec<u8>,
    pub(super) noise_turns: u32,
}
