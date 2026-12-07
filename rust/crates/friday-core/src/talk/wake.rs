use std::collections::VecDeque;

use friday_speech::{Speech, SpeechError};
use tokio::sync::mpsc::Receiver;
use unicode_normalization::UnicodeNormalization;

use crate::Settings;

const PREROLL_SAMPLES: usize = 40_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PhrasePosition {
    Trailing,
    FollowedByWords,
}

#[derive(Debug)]
pub struct WakePhrase {
    words: Vec<String>,
}

impl WakePhrase {
    pub fn from_settings(settings: &Settings) -> Self {
        Self::new(&settings.wake_phrase())
    }

    pub fn new(phrase: &str) -> Self {
        let phrase = normalize(phrase);
        Self {
            words: words(&phrase).map(str::to_owned).collect(),
        }
    }

    pub fn find(&self, transcript: &str) -> Option<PhrasePosition> {
        if self.words.is_empty() {
            return None;
        }
        let transcript = normalize(transcript);
        let mut tail = words(&transcript);
        while let Some(first) = tail.next() {
            let mut candidate = std::iter::once(first).chain(tail.clone());
            if candidate
                .by_ref()
                .take(self.words.len())
                .eq(self.words.iter().map(String::as_str))
            {
                return Some(if candidate.next().is_some() {
                    PhrasePosition::FollowedByWords
                } else {
                    PhrasePosition::Trailing
                });
            }
        }
        None
    }
}

fn normalize(text: &str) -> String {
    text.to_lowercase().nfc().collect()
}

fn words(text: &str) -> impl Iterator<Item = &str> + Clone {
    text.split(|ch: char| !ch.is_alphanumeric())
        .filter(|word| !word.is_empty())
}

#[derive(Debug)]
pub struct WakeMatch {
    pub transcript: String,
    pub position: PhrasePosition,
    pub preroll: Vec<f32>,
}

#[derive(Debug)]
pub struct WakeListener {
    phrase: WakePhrase,
    preroll: VecDeque<f32>,
    triggered: bool,
}

impl WakeListener {
    pub fn from_settings(settings: &Settings) -> Option<Self> {
        settings
            .wake_word()
            .then(|| Self::new(WakePhrase::from_settings(settings)))
    }

    pub fn new(phrase: WakePhrase) -> Self {
        Self {
            phrase,
            preroll: VecDeque::with_capacity(PREROLL_SAMPLES),
            triggered: false,
        }
    }

    pub fn buffer_frame(&mut self, frame: &[f32]) {
        let start = frame.len().saturating_sub(PREROLL_SAMPLES);
        let kept = frame.len().min(PREROLL_SAMPLES);
        let excess = (self.preroll.len() + kept).saturating_sub(PREROLL_SAMPLES);
        self.preroll.drain(..excess);
        self.preroll.extend(frame.iter().skip(start));
    }

    // Both partial and final results are cumulative within an utterance, not text deltas.
    // Wake is one-shot: the caller stops listening once conversation starts.
    pub fn observe(&mut self, transcript: String) -> Option<WakeMatch> {
        if self.triggered {
            return None;
        }
        let position = self.phrase.find(&transcript)?;
        self.triggered = true;
        Some(WakeMatch {
            transcript,
            position,
            preroll: self.preroll.drain(..).collect(),
        })
    }

    pub async fn listen(
        mut self,
        speech: &mut Speech,
        frames: &mut Receiver<Vec<f32>>,
    ) -> Result<Option<WakeMatch>, SpeechError> {
        while let Some(frame) = frames.recv().await {
            self.buffer_frame(&frame);
            if let Some(wake) = speech
                .accept(&frame)?
                .into_iter()
                .find_map(|text| self.observe(text))
            {
                return Ok(Some(wake));
            }
        }
        Ok(speech
            .finish()?
            .into_iter()
            .find_map(|text| self.observe(text)))
    }
}
