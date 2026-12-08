use std::fs;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::{Arc, Mutex, PoisonError};

use tokio::task::JoinHandle;

use crate::error::CoreError;
use crate::log::Log;

pub use super::wav::RATE;
use super::wav::WavWriter;

const FRAME_SAMPLES: usize = 320;
const ME_THRESHOLD: f32 = 0.012;
const OTHERS_THRESHOLD: f32 = 0.004;
const QUIET_CUT_SAMPLES: usize = RATE * 6 / 10;
const MAX_CHUNK_SAMPLES: usize = RATE * 20;
const PREROLL_SAMPLES: usize = RATE / 5;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TrackSource {
    Me,
    Others,
}

#[derive(Debug, Clone, PartialEq)]
pub struct TranscriptLine {
    pub start: f64,
    pub end: f64,
    pub source: TrackSource,
    pub text: String,
    pub speaker: String,
}

pub type TranscribeFuture<'a> = Pin<Box<dyn Future<Output = Result<String, String>> + Send + 'a>>;

pub trait MeetingTranscriber: Send + Sync {
    fn transcribe(&self, samples: Vec<f32>) -> TranscribeFuture<'_>;
}

struct TrackState {
    wav: WavWriter,
    threshold: f32,
    chunk: Vec<f32>,
    position: usize,
    heard: bool,
    quiet: usize,
}

impl TrackState {
    fn new(path: &Path, threshold: f32) -> Result<Self, CoreError> {
        Ok(Self {
            wav: WavWriter::create(path)?,
            threshold,
            chunk: Vec::new(),
            position: 0,
            heard: false,
            quiet: 0,
        })
    }

    fn take_chunk(&mut self) -> (f64, f64, Vec<f32>) {
        let mut samples = std::mem::take(&mut self.chunk);
        #[expect(
            clippy::cast_precision_loss,
            reason = "sample index fits accurately in f64"
        )]
        let start = (self.position.saturating_sub(samples.len())) as f64 / (RATE as f64);
        #[expect(
            clippy::cast_precision_loss,
            reason = "sample index fits accurately in f64"
        )]
        let end = (self.position as f64) / (RATE as f64);
        self.heard = false;
        self.quiet = 0;
        if samples.len() < RATE {
            samples.resize(RATE, 0.0);
        }
        (start, end, samples)
    }
}

struct RecordingInner {
    me: Option<TrackState>,
    others: Option<TrackState>,
    tasks: Vec<JoinHandle<Option<TranscriptLine>>>,
}

pub struct MeetingRecording {
    folder: PathBuf,
    automatic: bool,
    started_at: f64,
    transcriber: Arc<dyn MeetingTranscriber>,
    inner: Mutex<RecordingInner>,
}

impl std::fmt::Debug for MeetingRecording {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("MeetingRecording")
            .field("folder", &self.folder)
            .field("automatic", &self.automatic)
            .finish_non_exhaustive()
    }
}

impl MeetingRecording {
    pub fn open(
        folder: PathBuf,
        automatic: bool,
        started_at: f64,
        transcriber: Arc<dyn MeetingTranscriber>,
    ) -> Result<Self, CoreError> {
        fs::create_dir_all(&folder).map_err(|source| CoreError::Io {
            path: folder.clone(),
            source,
        })?;
        let me = TrackState::new(&folder.join("me.wav"), ME_THRESHOLD)?;
        let others = TrackState::new(&folder.join("others.wav"), OTHERS_THRESHOLD)?;
        Ok(Self {
            folder,
            automatic,
            started_at,
            transcriber,
            inner: Mutex::new(RecordingInner {
                me: Some(me),
                others: Some(others),
                tasks: Vec::new(),
            }),
        })
    }

    pub fn folder(&self) -> &Path {
        &self.folder
    }

    pub fn others_file(&self) -> PathBuf {
        self.folder.join("others.wav")
    }

    pub const fn automatic(&self) -> bool {
        self.automatic
    }

    pub const fn started_at(&self) -> f64 {
        self.started_at
    }

    pub fn feed(&self, source: TrackSource, samples: &[f32]) {
        if samples.is_empty() {
            return;
        }
        let mut ready = Vec::new();
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let slot = match source {
            TrackSource::Me => &mut guard.me,
            TrackSource::Others => &mut guard.others,
        };
        let Some(track) = slot.as_mut() else {
            return;
        };
        track.wav.write_samples(samples);
        for frame in samples.chunks(FRAME_SAMPLES) {
            let level = rms(frame);
            track.chunk.extend_from_slice(frame);
            track.position = track.position.saturating_add(frame.len());
            if level > track.threshold {
                track.heard = true;
                track.quiet = 0;
            } else {
                track.quiet = track.quiet.saturating_add(frame.len());
            }
            if !track.heard && track.chunk.len() > RATE {
                let drop_n = track.chunk.len().saturating_sub(PREROLL_SAMPLES);
                track.chunk.drain(..drop_n);
            } else if track.heard
                && ((track.quiet >= QUIET_CUT_SAMPLES && track.chunk.len() >= RATE)
                    || track.chunk.len() >= MAX_CHUNK_SAMPLES)
            {
                ready.push(track.take_chunk());
            }
        }
        for (start, end, chunk) in ready {
            guard.tasks.push(spawn_chunk(
                Arc::clone(&self.transcriber),
                source,
                start,
                end,
                chunk,
            ));
        }
    }

    pub async fn finish(&self) -> Vec<TranscriptLine> {
        let tasks = {
            let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            let me = guard.me.take();
            let others = guard.others.take();
            for (source, slot) in [(TrackSource::Me, me), (TrackSource::Others, others)] {
                if let Some(mut track) = slot {
                    if track.heard {
                        let (start, end, chunk) = track.take_chunk();
                        guard.tasks.push(spawn_chunk(
                            Arc::clone(&self.transcriber),
                            source,
                            start,
                            end,
                            chunk,
                        ));
                    }
                    track.wav.finalize();
                }
            }
            std::mem::take(&mut guard.tasks)
        };
        let mut lines = Vec::new();
        for task in tasks {
            if let Ok(Some(line)) = task.await {
                lines.push(line);
            }
        }
        lines.sort_by(|a, b| a.start.total_cmp(&b.start));
        lines
    }
}

fn spawn_chunk(
    transcriber: Arc<dyn MeetingTranscriber>,
    source: TrackSource,
    start: f64,
    end: f64,
    samples: Vec<f32>,
) -> JoinHandle<Option<TranscriptLine>> {
    tokio::spawn(async move {
        match transcriber.transcribe(samples).await {
            Ok(raw) => {
                let text = raw.trim().to_owned();
                (!text.is_empty()).then_some(TranscriptLine {
                    start,
                    end,
                    source,
                    text,
                    speaker: String::new(),
                })
            }
            Err(err) => {
                Log::write(&format!("meeting: transcription failed: {err}"));
                None
            }
        }
    })
}

fn rms(frame: &[f32]) -> f32 {
    if frame.is_empty() {
        return 0.0;
    }
    let energy: f32 = frame.iter().map(|s| s * s).sum();
    #[expect(
        clippy::cast_precision_loss,
        reason = "short audio frame length fits accurately in f32"
    )]
    (energy / (frame.len() as f32)).sqrt()
}
