use std::fmt;
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;

use friday_setup::config::LIVE_MODEL;

use crate::account::Account;
use crate::input_tools::ScreenTarget;
use crate::provider::Provider;
use crate::voice::{LiveOptions, LiveSession, VoiceSession};

pub const SPEECH_LEVEL: f32 = 0.15;

pub type AgentFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

pub fn pcm_level(pcm: &[u8]) -> f32 {
    let count = pcm.len() / 2;
    if count == 0 {
        return 0.0;
    }
    let mut energy = 0.0_f32;
    for chunk in pcm.chunks_exact(2) {
        if let [lo, hi] = chunk {
            let sample = i16::from_le_bytes([*lo, *hi]);
            let normalized = f32::from(sample) / 32_768.0;
            energy += normalized * normalized;
        }
    }
    #[expect(
        clippy::cast_precision_loss,
        reason = "PCM sample counts per chunk fit accurately in f32"
    )]
    let rms = (energy / count as f32).sqrt();
    (rms * 6.0).min(1.0)
}

pub fn pcm_le16_to_f32(pcm: &[u8]) -> Vec<f32> {
    let mut out = Vec::with_capacity(pcm.len() / 2);
    for chunk in pcm.chunks_exact(2) {
        if let [lo, hi] = chunk {
            out.push(f32::from(i16::from_le_bytes([*lo, *hi])) / 32_768.0);
        }
    }
    out
}

pub fn f32_to_pcm_le16(samples: &[f32]) -> Vec<u8> {
    let mut out = Vec::with_capacity(samples.len().saturating_mul(2));
    for &sample in samples {
        let clamped = sample.clamp(-1.0, 1.0);
        #[expect(
            clippy::cast_possible_truncation,
            reason = "clamped normalized sample in [-1.0, 1.0] fits in i16"
        )]
        let scaled = (clamped * 32_767.0).round() as i16;
        out.extend_from_slice(&scaled.to_le_bytes());
    }
    out
}

pub trait AudioDevice: Send + Sync + fmt::Debug {
    fn start_capture(&self) -> Result<(), String>;
    fn stop(&self);
    fn play(&self, pcm_24k_le16: &[u8]);
    fn flush_playback(&self);
    fn is_playing(&self) -> bool;
    fn start_wake(&self) -> Result<(), String> {
        Ok(())
    }
    fn stop_wake(&self) {}
}

#[derive(Debug, Default)]
pub struct NullAudioDevice;

impl AudioDevice for NullAudioDevice {
    fn start_capture(&self) -> Result<(), String> {
        Ok(())
    }
    fn stop(&self) {}
    fn play(&self, _pcm_24k_le16: &[u8]) {}
    fn flush_playback(&self) {}
    fn is_playing(&self) -> bool {
        false
    }
}

pub trait ScreenCapture: Send + Sync + fmt::Debug {
    fn capture(&self, max_width: u32, quality: f32) -> AgentFuture<'_, Option<Vec<u8>>>;
    fn front_window_cue(&self) -> Option<String> {
        None
    }
    fn latest_screen(&self) -> Option<ScreenTarget> {
        None
    }
}

#[derive(Debug, Default)]
pub struct NullScreenCapture;

impl ScreenCapture for NullScreenCapture {
    fn capture(&self, _max_width: u32, _quality: f32) -> AgentFuture<'_, Option<Vec<u8>>> {
        Box::pin(async { None })
    }
}

pub trait TalkOverTranscriber: Send + Sync + fmt::Debug {
    fn transcribe(&self, samples_16k: Vec<f32>) -> AgentFuture<'_, Result<String, String>>;
}

#[derive(Debug, Default)]
pub struct NullTranscriber;

impl TalkOverTranscriber for NullTranscriber {
    fn transcribe(&self, _samples_16k: Vec<f32>) -> AgentFuture<'_, Result<String, String>> {
        Box::pin(async { Ok(String::new()) })
    }
}

pub trait SessionFactory: Send + Sync + fmt::Debug {
    fn can_talk(&self) -> Result<(), String>;
    fn live_model_name(&self) -> String {
        LIVE_MODEL.to_owned()
    }
    fn open(&self, options: LiveOptions) -> Box<dyn VoiceSession>;
}

#[derive(Debug)]
pub struct LiveSessionFactory {
    account: Arc<Account>,
    provider: Option<Arc<Provider>>,
}

impl LiveSessionFactory {
    pub fn new(account: Arc<Account>, provider: Option<Arc<Provider>>) -> Self {
        Self { account, provider }
    }
}

impl SessionFactory for LiveSessionFactory {
    fn can_talk(&self) -> Result<(), String> {
        if let Some(provider) = &self.provider {
            let readiness = provider.readiness();
            if readiness.can_talk {
                return Ok(());
            }
            return Err(if readiness.uses_cloud {
                "Sign in to Friday or add an API key in Account".to_owned()
            } else {
                "Voice needs Friday Cloud or a Gemini API key in Account".to_owned()
            });
        }
        if self.account.state().cloud_ready() {
            Ok(())
        } else {
            Err("Sign in to Friday or add an API key in Account".to_owned())
        }
    }

    fn live_model_name(&self) -> String {
        if let Some(provider) = &self.provider {
            let custom = provider.settings().live_model;
            let trimmed = custom.trim();
            if !trimmed.is_empty() {
                return trimmed.to_owned();
            }
        }
        LIVE_MODEL.to_owned()
    }

    fn open(&self, options: LiveOptions) -> Box<dyn VoiceSession> {
        Box::new(LiveSession::open(Arc::clone(&self.account), options))
    }
}
