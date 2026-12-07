use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Sender;
use std::time::Duration;

use friday_platform::{Listening, PlatformError, TalkKey, TalkKeyEvent};
use friday_speech::{Speech, SpeechError};
use tokio::sync::mpsc;
use tokio::time::{Instant, timeout};

use super::{GestureEvent, PhrasePosition, Route, WakeListener, WakePhrase, drive};
use crate::Settings;

#[derive(Debug, thiserror::Error)]
enum ProbeError {
    #[error("scripted gesture did not produce toggle → edit → send → hold → release")]
    Gestures,
    #[error(
        "wake skipped: missing {0}; pass an installed model-cache directory as the first argument"
    )]
    Model(PathBuf),
    #[error("unexpected wake result for {0:?}")]
    Wake(String),
    #[error("cannot start paused selftest runtime: {0}")]
    Runtime(#[from] std::io::Error),
    #[error("selftest worker: {0}")]
    Worker(#[from] tokio::task::JoinError),
    #[error(transparent)]
    Speech(#[from] SpeechError),
}

struct Script {
    sender: std::sync::Mutex<Option<Sender<TalkKeyEvent>>>,
    listening: std::sync::Arc<AtomicBool>,
}

struct ScriptGuard(std::sync::Arc<AtomicBool>);

impl Listening for ScriptGuard {}

impl Drop for ScriptGuard {
    fn drop(&mut self) {
        self.0.store(false, Ordering::Relaxed);
    }
}

impl TalkKey for Script {
    fn listen(&self, sender: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError> {
        self.sender
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .replace(sender);
        self.listening.store(true, Ordering::Relaxed);
        Ok(Box::new(ScriptGuard(self.listening.clone())))
    }
}

impl Script {
    fn send(&self, edge: TalkKeyEvent) -> Result<(), ProbeError> {
        let sender = self.sender.lock().map_err(|_| ProbeError::Gestures)?;
        sender
            .as_ref()
            .ok_or(ProbeError::Gestures)?
            .send(edge)
            .map_err(|_| ProbeError::Gestures)
    }

    fn tap(&self) -> Result<(), ProbeError> {
        let at = Instant::now().into_std();
        self.send(TalkKeyEvent::Down(at))?;
        self.send(TalkKeyEvent::Up(at))
    }
}

async fn scripted_gestures() -> Result<(), ProbeError> {
    let key = Script {
        sender: std::sync::Mutex::new(None),
        listening: std::sync::Arc::default(),
    };
    let editing = AtomicBool::new(false);
    let (events, mut gestures) = mpsc::channel(8);
    let script = async {
        key.tap()?;
        if gestures.recv().await != Some(GestureEvent::Toggle) {
            return Err(ProbeError::Gestures);
        }
        key.tap()?;
        key.tap()?;
        if gestures.recv().await != Some(GestureEvent::Edit) {
            return Err(ProbeError::Gestures);
        }
        editing.store(true, Ordering::Relaxed);
        key.tap()?;
        if gestures.recv().await != Some(GestureEvent::SendEdit) {
            return Err(ProbeError::Gestures);
        }
        editing.store(false, Ordering::Relaxed);
        key.send(TalkKeyEvent::Down(Instant::now().into_std()))?;
        if gestures.recv().await != Some(GestureEvent::HoldStarted) {
            return Err(ProbeError::Gestures);
        }
        key.send(TalkKeyEvent::Up(Instant::now().into_std()))?;
        if gestures.recv().await != Some(GestureEvent::HoldReleased) {
            return Err(ProbeError::Gestures);
        }
        Ok(())
    };
    let result = tokio::select! {
        biased;
        result = drive(&key, || {
            if editing.load(Ordering::Relaxed) { Route::Editor } else { Route::Field }
        }, events) => result.map_err(|_| ProbeError::Gestures),
        result = timeout(Duration::from_secs(2), script) => result.map_err(|_| ProbeError::Gestures)?,
    };
    if key.listening.load(Ordering::Relaxed) {
        return Err(ProbeError::Gestures);
    }
    result
}

pub(crate) async fn gestures() -> bool {
    diagnostic(
        tokio::task::spawn_blocking(|| {
            tokio::runtime::Builder::new_current_thread()
                .enable_time()
                .start_paused(true)
                .build()?
                .block_on(scripted_gestures())
        })
        .await
        .map_err(ProbeError::from)
        .and_then(std::convert::identity),
    )
}

pub(crate) async fn wake(settings: &Settings, args: &[String]) -> bool {
    let cache = args.first().map_or_else(
        || {
            if cfg!(windows) {
                PathBuf::from(r"C:\friday\models")
            } else {
                dirs::home_dir()
                    .unwrap_or_default()
                    .join("friday-qa/models")
            }
        },
        PathBuf::from,
    );
    let phrase = settings.wake_phrase();
    diagnostic(
        tokio::task::spawn_blocking(move || {
            tokio::runtime::Builder::new_current_thread()
                .build()?
                .block_on(synthetic_wake(&cache, &phrase))
        })
        .await
        .map_err(ProbeError::from)
        .and_then(std::convert::identity),
    )
}

async fn synthetic_wake(cache: &Path, phrase: &str) -> Result<(), ProbeError> {
    for model in [
        "sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8",
        "kokoro-en-v0_19",
    ] {
        let path = cache.join(model);
        if !path.is_dir() {
            return Err(ProbeError::Model(path));
        }
    }
    let vad = cache.join("silero_vad.onnx");
    if !vad.is_file() {
        return Err(ProbeError::Model(vad));
    }

    let mut speech = Speech::open(cache)?;
    let request = format!("{phrase}, what time is it?");
    for (text, expected) in [
        (request.as_str(), true),
        ("We are going to the store on Friday.", false),
    ] {
        let source = speech.speak(text, 0)?.samples;
        // The fixed 24 → 16 kHz fixture conversion samples at 0, 1.5, 3, 4.5, …
        let mut pcm = Vec::with_capacity(source.len());
        for chunk in source.chunks_exact(3) {
            if let [a, b, c] = chunk {
                pcm.extend([*a, f32::midpoint(*b, *c)]);
            }
        }
        let (sender, mut frames) = mpsc::channel(pcm.len().div_ceil(512) + 32);
        for frame in pcm
            .chunks(512)
            .map(<[f32]>::to_vec)
            .chain((0..32).map(|_| vec![0.0; 512]))
        {
            sender
                .try_send(frame)
                .map_err(|_| ProbeError::Wake(text.to_owned()))?;
        }
        drop(sender);
        let wake = WakeListener::new(WakePhrase::new(phrase))
            .listen(&mut speech, &mut frames)
            .await?;
        let _remaining_transcripts = speech.finish()?;
        if wake.as_ref().is_some_and(|heard| {
            heard.position == PhrasePosition::FollowedByWords && !heard.preroll.is_empty()
        }) != expected
            || (!expected && wake.is_some())
        {
            return Err(ProbeError::Wake(text.to_owned()));
        }
    }
    Ok(())
}

fn diagnostic(result: Result<(), ProbeError>) -> bool {
    match result {
        Ok(()) => true,
        Err(error) => {
            eprintln!("{error}");
            false
        }
    }
}
