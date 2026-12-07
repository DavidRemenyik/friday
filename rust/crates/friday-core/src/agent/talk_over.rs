use std::collections::HashSet;
use std::sync::Arc;

use tokio::time::Instant;

use crate::log::Log;
use crate::voice::VoiceEvent;

use super::actor::AgentActor;
use super::ports::{SPEECH_LEVEL, pcm_le16_to_f32, pcm_level};

pub const TALK_OVER_LEVEL: f32 = 0.06;
pub const TALK_OVER_HOP_BYTES: usize = 16_000;
pub const TALK_OVER_HELD_MAX_BYTES: usize = 16_000 * 2 * 4;
pub const TALK_OVER_WINDOW_BYTES: usize = 16_000 * 2 * 3;
pub const TALK_OVER_REPLAY_CHUNK: usize = 3_200;
pub const TALK_OVER_SIMILARITY_LIMIT: f64 = 0.55;
const SPOKEN_SUFFIX_CHARS: usize = 1_000;

pub(super) struct TalkOverResult {
    pub(super) heard: String,
    pub(super) spoken: String,
}

#[derive(Debug, Default)]
pub struct TalkOverListener {
    held: Vec<u8>,
    hop: Vec<u8>,
    last_talked_over: bool,
}

impl TalkOverListener {
    pub fn held(&self) -> &[u8] {
        &self.held
    }

    pub const fn last_talked_over(&self) -> bool {
        self.last_talked_over
    }

    pub fn add(&mut self, pcm: &[u8]) -> Option<Vec<f32>> {
        self.held.extend_from_slice(pcm);
        if self.held.len() > TALK_OVER_HELD_MAX_BYTES {
            let excess = self.held.len().saturating_sub(TALK_OVER_HELD_MAX_BYTES);
            self.held.drain(..excess);
        }
        self.hop.extend_from_slice(pcm);
        if self.hop.len() < TALK_OVER_HOP_BYTES {
            return None;
        }
        let level = pcm_level(&self.hop);
        self.hop.clear();
        if level <= TALK_OVER_LEVEL {
            return None;
        }
        let start = self.held.len().saturating_sub(TALK_OVER_WINDOW_BYTES);
        let window = self.held.get(start..)?;
        Some(pcm_le16_to_f32(window))
    }

    pub fn confirm(&mut self, heard: &str, spoken: &str) -> bool {
        let now = talks_over(heard, spoken);
        let confirmed = now && self.last_talked_over;
        self.last_talked_over = now;
        confirmed
    }
}

pub fn talks_over(heard: &str, spoken: &str) -> bool {
    let hers: HashSet<String> = words(spoken).collect();
    let new_words = words(heard).filter(|word| !hers.contains(word)).count();
    if new_words < 2 {
        return false;
    }
    let spoken_tail = suffix_chars(spoken, SPOKEN_SUFFIX_CHARS);
    sounds_like(heard, &spoken_tail) < TALK_OVER_SIMILARITY_LIMIT
}

pub fn sounds_like(heard: &str, spoken: &str) -> f64 {
    let a: Vec<char> = letters(heard).collect();
    let b: Vec<char> = letters(spoken).collect();
    if a.is_empty() {
        return 1.0;
    }
    let mut previous = vec![0usize; b.len().saturating_add(1)];
    for (i_idx, &ca) in a.iter().enumerate() {
        let i = i_idx.saturating_add(1);
        let mut current = vec![i; b.len().saturating_add(1)];
        for (j_idx, &cb) in b.iter().enumerate() {
            let j = j_idx.saturating_add(1);
            let del = previous.get(j).copied().unwrap_or(i).saturating_add(1);
            let ins = current.get(j_idx).copied().unwrap_or(i).saturating_add(1);
            let sub_cost = usize::from(ca != cb);
            let sub = previous
                .get(j_idx)
                .copied()
                .unwrap_or(i)
                .saturating_add(sub_cost);
            if let Some(slot) = current.get_mut(j) {
                *slot = del.min(ins).min(sub);
            }
        }
        previous = current;
    }
    let best = previous.iter().copied().min().unwrap_or(a.len());
    #[expect(
        clippy::cast_precision_loss,
        reason = "character counts for spoken transcripts fit accurately in f64"
    )]
    {
        1.0 - (best as f64) / (a.len() as f64)
    }
}

impl AgentActor {
    pub(super) fn hold_while_speaking(&mut self, pcm: &[u8]) {
        let Some(window) = self.rt.talk_over.add(pcm) else {
            return;
        };
        if self.rt.checking_talk_over {
            return;
        }
        self.rt.checking_talk_over = true;
        let spoken = self.rt.spoken_aloud.clone();
        let transcriber = Arc::clone(&self.deps.transcriber);
        let tx = self.ch.talk_over_tx.clone();
        let task = tokio::spawn(async move {
            let heard = match transcriber.transcribe(window).await {
                Ok(text) => text,
                Err(err) => {
                    Log::write(&format!("agent: talk-over check failed: {err}"));
                    String::new()
                }
            };
            let _sent = tx.send(TalkOverResult { heard, spoken }).await;
        });
        self.rt.talk_over_task = Some(task.abort_handle());
    }

    pub(super) async fn handle_talk_over_result(&mut self, result: TalkOverResult) {
        self.rt.checking_talk_over = false;
        self.rt.talk_over_task = None;
        if !self.speaking_aloud() {
            return;
        }
        let confirmed = self.rt.talk_over.confirm(&result.heard, &result.spoken);
        Log::write(&format!(
            "agent: while Friday spoke, Parakeet heard \"{}\" (not hers: {}, stops her: {confirmed})",
            result.heard,
            self.rt.talk_over.last_talked_over()
        ));
        if confirmed {
            self.talked_over(&result.heard).await;
        }
    }

    async fn talked_over(&mut self, heard: &str) {
        Log::write(&format!(
            "agent: you talked over Friday; she stops (heard \"{heard}\")"
        ));
        self.log_while_speaking("you talked over her");
        let streaming = self.rt.replying;
        Log::write(&format!(
            "agent: at the cut, her reply was {}, {}",
            if streaming {
                "still arriving"
            } else {
                "all received"
            },
            if self.deps.audio.is_playing() {
                "still playing"
            } else {
                "not playing"
            }
        ));
        self.rt.talked_over_at = Some((Instant::now(), false));
        let held = self.rt.talk_over.held().to_vec();
        self.handle_voice_event(VoiceEvent::Interrupted).await;
        if self.rt.tool_work.is_some() {
            Log::write("agent: talking over her cancels the running tool calls");
            self.cancel_tools();
        }
        self.rt.cut_off = streaming;
        self.forget_spoken_aloud();
        for chunk in held.chunks(TALK_OVER_REPLAY_CHUNK) {
            self.stream(chunk.to_vec(), 0.0);
        }
    }
}

#[derive(Debug, Default)]
pub(super) struct MicStats {
    pub(super) running_since: Option<Instant>,
    pub(super) chunks: u64,
    pub(super) silent: u64,
    pub(super) loudest: f32,
}

#[derive(Debug, Default)]
pub(super) struct WhileSpeaking {
    pub(super) raw: f32,
    pub(super) cleaned: f32,
    pub(super) speech: u64,
}

impl MicStats {
    pub(super) fn count(&mut self, while_speaking: &mut WhileSpeaking, level: f32, playing: bool) {
        if self.running_since.is_none() {
            return;
        }
        self.chunks = self.chunks.saturating_add(1);
        self.loudest = self.loudest.max(level);
        if playing {
            while_speaking.cleaned = while_speaking.cleaned.max(level);
            if level > SPEECH_LEVEL {
                while_speaking.speech = while_speaking.speech.saturating_add(1);
            }
        }
        if level == 0.0 {
            self.silent = self.silent.saturating_add(1);
        }
    }
}

fn words(text: &str) -> impl Iterator<Item = String> + '_ {
    text.split(|ch: char| !ch.is_alphanumeric())
        .filter(|part| !part.is_empty())
        .map(str::to_lowercase)
}

fn letters(text: &str) -> impl Iterator<Item = char> + '_ {
    text.chars()
        .filter(|ch| ch.is_alphanumeric())
        .flat_map(char::to_lowercase)
}

fn suffix_chars(text: &str, max_chars: usize) -> String {
    let count = text.chars().count();
    if count <= max_chars {
        return text.to_owned();
    }
    text.chars().skip(count.saturating_sub(max_chars)).collect()
}
