use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Instant;

use friday_speech::Speech;

use super::ports::{DictationTranscriber, WriterFuture};
use super::types::WriterError;

const MODEL_DIRS: &[&str] = &[
    "sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8",
    "kokoro-en-v0_19",
];

#[derive(Debug)]
pub struct SpeechDictationTranscriber {
    speech: Arc<Mutex<Speech>>,
}

#[derive(Debug)]
pub struct LazySpeechDictationTranscriber {
    cache: PathBuf,
    speech: Arc<Mutex<Option<Speech>>>,
}

impl LazySpeechDictationTranscriber {
    pub fn new(cache: PathBuf) -> Self {
        Self {
            cache,
            speech: Arc::new(Mutex::new(None)),
        }
    }
}

impl DictationTranscriber for LazySpeechDictationTranscriber {
    fn transcribe_pcm_16k<'a>(
        &'a self,
        samples: &'a [f32],
    ) -> WriterFuture<'a, Result<String, WriterError>> {
        let owned = samples.to_vec();
        let cache = self.cache.clone();
        let slot = Arc::clone(&self.speech);
        Box::pin(async move {
            tokio::task::spawn_blocking(move || {
                let mut guard = slot.lock().unwrap_or_else(PoisonError::into_inner);
                if guard.is_none() {
                    let opened =
                        Speech::open(&cache).map_err(|err| WriterError::Speech(err.to_string()))?;
                    *guard = Some(opened);
                }
                let Some(speech) = guard.as_mut() else {
                    return Err(WriterError::Speech("speech engine unavailable".to_owned()));
                };
                transcribe_with_speech(speech, &owned)
            })
            .await
            .map_err(|err| WriterError::Speech(err.to_string()))?
        })
    }
}

fn transcribe_with_speech(speech: &mut Speech, samples: &[f32]) -> Result<String, WriterError> {
    let mut segments = speech
        .accept(samples)
        .map_err(|err| WriterError::Speech(err.to_string()))?;
    let trailing = speech
        .finish()
        .map_err(|err| WriterError::Speech(err.to_string()))?;
    segments.extend(trailing);
    Ok(segments
        .into_iter()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join(" "))
}

impl SpeechDictationTranscriber {
    pub fn open(cache: &Path) -> Result<Self, WriterError> {
        let speech = Speech::open(cache).map_err(|err| WriterError::Speech(err.to_string()))?;
        Ok(Self {
            speech: Arc::new(Mutex::new(speech)),
        })
    }

    pub fn from_shared(speech: Arc<Mutex<Speech>>) -> Self {
        Self { speech }
    }

    pub fn transcribe_blocking(&self, samples: &[f32]) -> Result<String, WriterError> {
        let mut speech = self.speech.lock().unwrap_or_else(PoisonError::into_inner);
        transcribe_with_speech(&mut speech, samples)
    }
}

impl DictationTranscriber for SpeechDictationTranscriber {
    fn transcribe_pcm_16k<'a>(
        &'a self,
        samples: &'a [f32],
    ) -> WriterFuture<'a, Result<String, WriterError>> {
        let owned = samples.to_vec();
        let speech = Arc::clone(&self.speech);
        Box::pin(async move {
            tokio::task::spawn_blocking(move || {
                SpeechDictationTranscriber::from_shared(speech).transcribe_blocking(&owned)
            })
            .await
            .map_err(|err| WriterError::Speech(err.to_string()))?
        })
    }
}

pub fn resample_24k_to_16k(source: &[f32]) -> Vec<f32> {
    let mut pcm = Vec::with_capacity((source.len() * 2) / 3 + 2);
    for chunk in source.chunks_exact(3) {
        if let [a, b, c] = chunk {
            pcm.extend([*a, f32::midpoint(*b, *c)]);
        }
    }
    pcm
}

pub fn default_model_cache(args: &[String]) -> PathBuf {
    args.iter().find(|arg| !arg.starts_with('-')).map_or_else(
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
    )
}

pub fn models_present(cache: &Path) -> Result<(), PathBuf> {
    for dir in MODEL_DIRS {
        let path = cache.join(dir);
        if !path.is_dir() {
            return Err(path);
        }
    }
    let vad = cache.join("silero_vad.onnx");
    if !vad.is_file() {
        return Err(vad);
    }
    Ok(())
}

pub fn synthesize_dictation_16k(speech: &Speech, phrase: &str) -> Result<Vec<f32>, WriterError> {
    let synth = speech
        .speak(phrase, 0)
        .map_err(|err| WriterError::Speech(err.to_string()))?;
    let mut pcm = resample_24k_to_16k(&synth.samples);
    let pad = (512 - (pcm.len() % 512)) % 512;
    pcm.extend(std::iter::repeat_n(0.0_f32, pad + 16 * 512));
    Ok(pcm)
}

pub async fn dictation_selftest(args: &[String]) -> bool {
    let cache = default_model_cache(args);
    let result = tokio::task::spawn_blocking(move || run_dictation_check(&cache)).await;
    match result {
        Ok(Ok(passed)) => passed,
        Ok(Err(msg)) => {
            eprintln!("dictation failed: {msg}");
            false
        }
        Err(err) => {
            eprintln!("dictation worker failed: {err}");
            false
        }
    }
}

fn run_dictation_check(cache: &Path) -> Result<bool, String> {
    if let Err(missing) = models_present(cache) {
        return Err(format!(
            "missing {}; pass an installed model-cache directory as the first argument",
            missing.display()
        ));
    }
    let speech = Speech::open(cache).map_err(|err| err.to_string())?;
    let pcm = synthesize_dictation_16k(&speech, "Please move the meeting to Thursday afternoon.")
        .map_err(|err| err.to_string())?;
    let transcriber = SpeechDictationTranscriber::from_shared(Arc::new(Mutex::new(speech)));
    let started = Instant::now();
    let text = transcriber
        .transcribe_blocking(&pcm)
        .map_err(|err| err.to_string())?;
    println!(
        "Parakeet heard in {} ms: {text}",
        started.elapsed().as_millis()
    );
    Ok(text.to_lowercase().contains("thursday"))
}
