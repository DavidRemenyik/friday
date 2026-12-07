mod models;

use std::{
    path::Path,
    sync::{Arc, OnceLock},
    time::{Duration, Instant},
};

use models::{Models, model_path};
use sherpa_onnx::{
    GenerationConfig, OfflineModelConfig, OfflineRecognizer, OfflineRecognizerConfig,
    OfflineTransducerModelConfig, OfflineTts, OfflineTtsConfig, OfflineTtsKokoroModelConfig,
    OfflineTtsModelConfig, SileroVadModelConfig, VadModelConfig, VoiceActivityDetector,
};

const INPUT_RATE: i32 = 16_000;
pub const OUTPUT_RATE: u32 = 24_000;

#[derive(Debug, thiserror::Error)]
pub enum SpeechError {
    #[error("model cache I/O: {0}")]
    Io(#[from] std::io::Error),
    #[error("model download: {0}")]
    Download(#[from] Box<ureq::Error>),
    #[error("downloaded model failed size or SHA-256 verification: {0}")]
    Checksum(&'static str),
    #[error("model path must be UTF-8 and contain no NUL")]
    Path,
    #[error("{0} model could not initialize")]
    Initialize(&'static str),
    #[error("Kokoro requires nonempty text without NUL and a valid speaker ID")]
    Text,
    #[error("{0} returned no output")]
    Inference(&'static str),
}

/// Normalized mono PCM at 24 kHz with the warm-model time to the first nonempty callback.
#[derive(Debug)]
pub struct Synthesis {
    pub samples: Vec<f32>,
    pub first_audio: Duration,
}

pub struct Speech {
    recognizer: OfflineRecognizer,
    vad: VoiceActivityDetector,
    tts: OfflineTts,
}

impl std::fmt::Debug for Speech {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Speech").finish_non_exhaustive()
    }
}

impl Speech {
    pub fn open(cache: &Path) -> Result<Self, SpeechError> {
        let models = Models::prepare(cache)?;
        let asr_path = |file| model_path(&models.parakeet.join(file)).map(Some);
        let tts_path = |file| model_path(&models.kokoro.join(file)).map(Some);
        let recognizer = OfflineRecognizer::create(&OfflineRecognizerConfig {
            model_config: OfflineModelConfig {
                transducer: OfflineTransducerModelConfig {
                    encoder: asr_path("encoder.int8.onnx")?,
                    decoder: asr_path("decoder.int8.onnx")?,
                    joiner: asr_path("joiner.int8.onnx")?,
                },
                tokens: asr_path("tokens.txt")?,
                num_threads: 4,
                provider: Some("cpu".into()),
                model_type: Some("nemo_transducer".into()),
                ..OfflineModelConfig::default()
            },
            decoding_method: Some("greedy_search".into()),
            ..OfflineRecognizerConfig::default()
        })
        .ok_or(SpeechError::Initialize("Parakeet"))?;
        let vad = VoiceActivityDetector::create(
            &VadModelConfig {
                silero_vad: SileroVadModelConfig {
                    model: Some(model_path(&models.silero)?),
                    threshold: 0.5,
                    min_silence_duration: 0.55,
                    min_speech_duration: 0.12,
                    window_size: 512,
                    max_speech_duration: 30.0,
                },
                sample_rate: INPUT_RATE,
                num_threads: 1,
                provider: Some("cpu".into()),
                ..VadModelConfig::default()
            },
            35.0,
        )
        .ok_or(SpeechError::Initialize("Silero"))?;
        let tts = OfflineTts::create(&OfflineTtsConfig {
            model: OfflineTtsModelConfig {
                kokoro: OfflineTtsKokoroModelConfig {
                    model: tts_path("model.onnx")?,
                    voices: tts_path("voices.bin")?,
                    tokens: tts_path("tokens.txt")?,
                    data_dir: tts_path("espeak-ng-data")?,
                    length_scale: 1.0,
                    ..OfflineTtsKokoroModelConfig::default()
                },
                num_threads: 4,
                provider: Some("cpu".into()),
                ..OfflineTtsModelConfig::default()
            },
            max_num_sentences: 1,
            ..OfflineTtsConfig::default()
        })
        .filter(|tts| u32::try_from(tts.sample_rate()) == Ok(OUTPUT_RATE))
        .ok_or(SpeechError::Initialize("Kokoro at 24 kHz"))?;
        Ok(Self {
            recognizer,
            vad,
            tts,
        })
    }

    /// Accepts normalized mono 16 kHz PCM and returns transcripts as speech segments end.
    pub fn accept(&mut self, pcm: &[f32]) -> Result<Vec<String>, SpeechError> {
        let mut texts = Vec::new();
        for chunk in pcm.chunks(512) {
            self.vad.accept_waveform(chunk);
            self.decode_ready(&mut texts)?;
        }
        Ok(texts)
    }

    /// Flushes a final speech segment and resets VAD for a new utterance.
    pub fn finish(&mut self) -> Result<Vec<String>, SpeechError> {
        self.vad.flush();
        let mut texts = Vec::new();
        let result = self.decode_ready(&mut texts);
        self.vad.reset();
        result.map(|()| texts)
    }

    fn decode_ready(&self, texts: &mut Vec<String>) -> Result<(), SpeechError> {
        while let Some(segment) = self.vad.front() {
            let stream = self.recognizer.create_stream();
            stream.accept_waveform(INPUT_RATE, segment.samples());
            self.recognizer.decode(&stream);
            self.vad.pop();
            let result = stream
                .get_result()
                .ok_or(SpeechError::Inference("Parakeet"))?;
            if !result.text.trim().is_empty() {
                texts.push(result.text);
            }
        }
        Ok(())
    }

    pub fn speak(&self, text: &str, speaker: i32) -> Result<Synthesis, SpeechError> {
        if text.trim().is_empty()
            || text.contains('\0')
            || !(0..self.tts.num_speakers()).contains(&speaker)
        {
            return Err(SpeechError::Text);
        }
        let start = Instant::now();
        let first = Arc::new(OnceLock::new());
        let stamp = Arc::clone(&first);
        let callback = move |samples: &[f32], _: f32| {
            if !samples.is_empty() {
                let _: &Duration = stamp.get_or_init(|| start.elapsed());
            }
            true
        };
        let config = GenerationConfig {
            sid: speaker,
            speed: 1.0,
            ..GenerationConfig::default()
        };
        let audio = self
            .tts
            .generate_with_config(text, &config, Some(callback))
            .filter(|audio| !audio.samples().is_empty())
            .ok_or(SpeechError::Inference("Kokoro"))?;
        Ok(Synthesis {
            first_audio: first.get().copied().unwrap_or_else(|| start.elapsed()),
            samples: audio.samples().to_vec(),
        })
    }
}
