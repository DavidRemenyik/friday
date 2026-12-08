use std::collections::VecDeque;
use std::path::Path;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::{Value, json};

use crate::chronicle::{StructuredFuture, StructuredModel};
use crate::memory::{MemoryError, MemoryModel, ModelFuture};

use super::recording::{MeetingTranscriber, RATE, TrackSource, TranscribeFuture};
use super::{SpeakerDiarizer, TimedSpeakerSegment};

pub(super) struct ScriptedTranscriber(pub(super) Mutex<VecDeque<String>>);

impl MeetingTranscriber for ScriptedTranscriber {
    fn transcribe(&self, _samples: Vec<f32>) -> TranscribeFuture<'_> {
        let next = self
            .0
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .pop_front()
            .unwrap_or_default();
        Box::pin(async move { Ok(next) })
    }
}

pub(super) struct StubDiarizer(pub(super) Vec<TimedSpeakerSegment>);

impl SpeakerDiarizer for StubDiarizer {
    fn diarize(&self, _others_audio: &Path) -> Result<Vec<TimedSpeakerSegment>, String> {
        Ok(self.0.clone())
    }
}

pub(super) struct StubMeetingModel;

impl StructuredModel for StubMeetingModel {
    fn structured<'a>(
        &'a self,
        _model: &'a str,
        _instruction: &'a str,
        _prompt: &'a str,
        _timeout: Duration,
    ) -> StructuredFuture<'a> {
        Box::pin(async {
            Ok(json!({
                "title": "Launch Review",
                "summary": "Anna and Bob agreed to move the launch to March while I update the budget sheet.",
                "decisions": ["Move launch to March"],
                "action_items": [
                    { "owner": "Bob", "task": "Send the new plan", "due": "Friday" },
                    { "owner": "Me", "task": "Update the budget sheet", "due": "tomorrow" }
                ],
                "speakers": { "Speaker 1": "Anna", "Speaker 2": "Bob" }
            }))
        })
    }
}

pub(super) struct CaptureDreamPrompt(pub(super) Arc<Mutex<String>>);

impl MemoryModel for CaptureDreamPrompt {
    fn generate<'a>(&'a self, _model: &'a str, body: Value) -> ModelFuture<'a> {
        let text = body
            .pointer("/contents/0/parts/0/text")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned();
        *self.0.lock().unwrap_or_else(PoisonError::into_inner) = text;
        Box::pin(async {
            Ok::<Value, MemoryError>(json!({
                "candidates": [{ "content": { "parts": [{ "text": "{}" }] } }]
            }))
        })
    }
}

fn tone_burst(sample_count: usize, amplitude: f32) -> Vec<f32> {
    (0..sample_count)
        .map(|i| {
            #[expect(clippy::cast_precision_loss, reason = "sample index fits in f32")]
            let t = (i as f32) / (RATE as f32);
            amplitude * (2.0 * std::f32::consts::PI * 440.0 * t).sin()
        })
        .collect()
}

pub(super) fn build_synthetic_call() -> (
    Vec<f32>,
    Vec<f32>,
    Vec<TimedSpeakerSegment>,
    VecDeque<String>,
) {
    let script: &[(TrackSource, &str, &str)] = &[
        (
            TrackSource::Others,
            "a",
            "Hi everyone, this is Anna. Thanks for joining.",
        ),
        (
            TrackSource::Me,
            "m",
            "Thanks Anna. Let us start with the launch date.",
        ),
        (
            TrackSource::Others,
            "b",
            "This is Bob. Let us move the launch to March.",
        ),
        (
            TrackSource::Others,
            "a",
            "Agreed on March, and Bob sends the plan Friday.",
        ),
        (
            TrackSource::Me,
            "m",
            "Great. I will update the budget sheet tomorrow.",
        ),
        (
            TrackSource::Others,
            "b",
            "Perfect, I will send the plan on Friday.",
        ),
    ];
    let (mut me, mut others, mut segs, mut queue) =
        (Vec::new(), Vec::new(), Vec::new(), VecDeque::new());
    let mut cursor = 0.0f64;
    let burst = tone_burst(RATE * 6 / 5, 0.25);
    for &(source, speaker_id, text) in script {
        let mut speech = burst.clone();
        speech.resize(speech.len() + RATE, 0.0);
        let silence = vec![0.0f32; speech.len()];
        if source == TrackSource::Others {
            segs.push(TimedSpeakerSegment {
                start: cursor,
                end: cursor + 1.2,
                speaker_id: speaker_id.to_owned(),
            });
            others.extend_from_slice(&speech);
            me.extend_from_slice(&silence);
        } else {
            me.extend_from_slice(&speech);
            others.extend_from_slice(&silence);
        }
        queue.push_back(text.to_owned());
        cursor += 2.2;
    }
    (me, others, segs, queue)
}
