pub mod mic_users;
pub mod notes;
pub mod recording;
pub mod selftest;
mod selftest_stubs;
pub mod tap_selftest;
mod wav;

use std::collections::HashMap;
use std::path::Path;

use crate::agent::sounds_like;

pub use mic_users::{MicUser, MicrophoneWatcher, NoopMicrophoneWatcher, PipewireMicrophoneWatcher};
pub use notes::{WriteNotesParams, format_transcript, stamp, write_notes};
pub use recording::{MeetingRecording, MeetingTranscriber, RATE, TrackSource, TranscriptLine};
pub use selftest::selftest;
pub use tap_selftest::tap_selftest;

pub const RECORDING_NOTE: &str = "Taking notes on this call. They save when it ends.";
pub const CALL_POLL_SECS: u64 = 3;
pub const CALL_END_GRACE_SECS: f64 = 10.0;
const ECHO_WINDOW_SECS: f64 = 1.5;
const ECHO_SIMILARITY_LIMIT: f64 = 0.6;

const CALL_APPS: &[&str] = &[
    "us.zoom.xos",
    "zoom",
    "com.microsoft.teams",
    "ms-teams",
    "teams",
    "com.apple.facetime",
    "com.apple.avconferenced",
    "com.cisco.webex",
    "com.webex",
    "webex",
    "com.tinyspeck.slackmacgap",
    "slack",
    "com.hnc.discord",
    "discord",
    "net.whatsapp",
    "desktop.whatsapp",
    "whatsapp",
    "ru.keepcoder.telegram",
    "telegram",
    "com.skype",
    "skype",
    "com.ringcentral",
    "ringcentral",
    "com.logmein.goto",
    "com.google.chrome",
    "chrome",
    "com.apple.safari",
    "com.apple.webkit.gpu",
    "company.thebrowser",
    "com.brave.browser",
    "brave",
    "com.microsoft.edgemac",
    "msedge",
    "edge",
    "org.mozilla.firefox",
    "firefox",
    "com.vivaldi.vivaldi",
    "vivaldi",
    "com.operasoftware.opera",
    "opera",
    "ai.perplexity.comet",
    "com.openai.atlas",
    "org.chromium.chromium",
    "chromium",
    "zen",
    "librewolf",
];

pub fn is_call(app_id: &str) -> bool {
    let lower = app_id.trim().to_ascii_lowercase();
    !lower.is_empty() && CALL_APPS.iter().any(|prefix| lower.starts_with(prefix))
}

#[derive(Debug, Clone, PartialEq)]
pub struct TimedSpeakerSegment {
    pub start: f64,
    pub end: f64,
    pub speaker_id: String,
}

pub trait SpeakerDiarizer: Send + Sync {
    fn diarize(&self, others_audio: &Path) -> Result<Vec<TimedSpeakerSegment>, String>;
}

#[derive(Debug, Default)]
pub struct NoopDiarizer;

impl SpeakerDiarizer for NoopDiarizer {
    fn diarize(&self, _others_audio: &Path) -> Result<Vec<TimedSpeakerSegment>, String> {
        Ok(Vec::new())
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MonitorAction {
    None,
    OfferNotes,
    DismissAndStop { stop_automatic: bool },
}

#[derive(Debug, Default)]
pub struct CallMonitor {
    call_seen_at: Option<f64>,
    offered: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecordingMode {
    Idle,
    Manual,
    Automatic,
}

#[derive(Debug, Clone, Copy)]
pub struct PollContext {
    pub now: f64,
    pub self_pid: u32,
    pub mode: RecordingMode,
    pub enabled: bool,
    pub onboarding_needed: bool,
}

impl CallMonitor {
    pub fn poll(&mut self, ctx: PollContext, users: &[MicUser]) -> MonitorAction {
        let active_call = users
            .iter()
            .any(|u| u.pid != ctx.self_pid && is_call(&u.app_id));
        if active_call {
            self.call_seen_at = Some(ctx.now);
            if ctx.mode == RecordingMode::Idle
                && !self.offered
                && ctx.enabled
                && !ctx.onboarding_needed
            {
                self.offered = true;
                return MonitorAction::OfferNotes;
            }
            return MonitorAction::None;
        }
        let Some(seen) = self.call_seen_at else {
            return MonitorAction::None;
        };
        if ctx.now - seen <= CALL_END_GRACE_SECS {
            return MonitorAction::None;
        }
        self.call_seen_at = None;
        self.offered = false;
        MonitorAction::DismissAndStop {
            stop_automatic: ctx.mode == RecordingMode::Automatic,
        }
    }

    pub const fn has_active_call(&self) -> bool {
        self.call_seen_at.is_some()
    }
}

pub fn without_echo(lines: &[TranscriptLine]) -> Vec<TranscriptLine> {
    let others: Vec<&TranscriptLine> = lines
        .iter()
        .filter(|l| l.source == TrackSource::Others)
        .collect();
    lines
        .iter()
        .filter(|line| {
            line.source == TrackSource::Others
                || !others.iter().any(|other| {
                    other.start < line.end + ECHO_WINDOW_SECS
                        && line.start < other.end + ECHO_WINDOW_SECS
                        && sounds_like(&line.text, &other.text) > ECHO_SIMILARITY_LIMIT
                })
        })
        .cloned()
        .collect()
}

pub fn label_speakers(lines: &mut [TranscriptLine], segments: &[TimedSpeakerSegment]) {
    let mut numbers: HashMap<String, usize> = HashMap::new();
    for line in lines.iter_mut() {
        if line.source == TrackSource::Me {
            "Me".clone_into(&mut line.speaker);
            continue;
        }
        let best = segments
            .iter()
            .map(|seg| (seg, seg.end.min(line.end) - seg.start.max(line.start)))
            .max_by(|a, b| a.1.total_cmp(&b.1));
        if let Some((seg, overlap)) = best
            && overlap > 0.0
        {
            let next_num = numbers.len() + 1;
            let num = *numbers.entry(seg.speaker_id.clone()).or_insert(next_num);
            line.speaker = format!("Speaker {num}");
        } else {
            "Them".clone_into(&mut line.speaker);
        }
    }
}
