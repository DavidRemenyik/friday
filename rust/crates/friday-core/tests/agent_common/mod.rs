#![expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]
#![expect(
    dead_code,
    reason = "shared fixture helpers used selectively by each agent integration test binary"
)]

use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use friday_core::agent::{
    AgentConfig, AgentDeps, AgentFuture, AgentHandle, AudioDevice, ScreenCapture, SessionFactory,
    TalkOverTranscriber,
};
use friday_core::memory::{Memory, MemoryModel, ModelFuture, current_platform};
use friday_core::voice::{
    CommandError, LiveOptions, VoiceEvent, VoiceFuture, VoiceInput, VoiceSession,
};
use friday_core::{FridayHome, Settings};
use serde_json::{Value, json};
use tokio::sync::{Notify, mpsc};

#[derive(Debug)]
pub(crate) struct FakeSession {
    pub(crate) ready: Arc<AtomicBool>,
    pub(crate) holds_turns: Arc<AtomicBool>,
    pub(crate) sent: Arc<Mutex<Vec<VoiceInput>>>,
    events: mpsc::Receiver<VoiceEvent>,
}

impl VoiceSession for FakeSession {
    fn is_ready(&self) -> bool {
        self.ready.load(Ordering::Acquire)
    }
    fn reconnects(&self) -> usize {
        0
    }
    fn wants_automatic_frames(&self) -> bool {
        false
    }
    fn supports_deferred_tool_reply(&self) -> bool {
        true
    }
    fn set_holds_turns(&self, holds: bool) {
        self.holds_turns.store(holds, Ordering::Relaxed);
    }
    fn send(&self, input: VoiceInput) -> Result<(), CommandError> {
        self.sent.lock().unwrap().push(input);
        Ok(())
    }
    fn next_event(&mut self) -> VoiceFuture<'_, Option<VoiceEvent>> {
        Box::pin(self.events.recv())
    }
    fn close(&mut self) -> VoiceFuture<'_, ()> {
        Box::pin(async {
            self.ready.store(false, Ordering::Release);
        })
    }
}

#[derive(Debug)]
pub(crate) struct FakeFactory {
    pub(crate) allow_talk: bool,
    pub(crate) ready: Arc<AtomicBool>,
    pub(crate) holds_turns: Arc<AtomicBool>,
    pub(crate) sent: Arc<Mutex<Vec<VoiceInput>>>,
    rx: Mutex<Option<mpsc::Receiver<VoiceEvent>>>,
}

impl FakeFactory {
    pub(crate) fn new(rx: mpsc::Receiver<VoiceEvent>) -> Arc<Self> {
        Arc::new(Self {
            allow_talk: true,
            ready: Arc::new(AtomicBool::new(false)),
            holds_turns: Arc::new(AtomicBool::new(false)),
            sent: Arc::new(Mutex::new(Vec::new())),
            rx: Mutex::new(Some(rx)),
        })
    }
}

impl SessionFactory for FakeFactory {
    fn can_talk(&self) -> Result<(), String> {
        if self.allow_talk {
            Ok(())
        } else {
            Err("Sign in to Friday or add an API key in Account".to_owned())
        }
    }
    fn open(&self, options: LiveOptions) -> Box<dyn VoiceSession> {
        self.holds_turns
            .store(options.holds_turns, Ordering::Relaxed);
        let events = self
            .rx
            .lock()
            .unwrap()
            .take()
            .unwrap_or_else(|| mpsc::channel(1).1);
        Box::new(FakeSession {
            ready: Arc::clone(&self.ready),
            holds_turns: Arc::clone(&self.holds_turns),
            sent: Arc::clone(&self.sent),
            events,
        })
    }
}

#[derive(Debug, Default)]
pub(crate) struct FakeAudio {
    pub(crate) playing: AtomicBool,
    pub(crate) flushes: AtomicUsize,
    pub(crate) played_bytes: AtomicUsize,
}

impl AudioDevice for FakeAudio {
    fn start_capture(&self) -> Result<(), String> {
        Ok(())
    }
    fn stop(&self) {
        self.playing.store(false, Ordering::Relaxed);
    }
    fn play(&self, pcm: &[u8]) {
        self.playing.store(true, Ordering::Relaxed);
        self.played_bytes.fetch_add(pcm.len(), Ordering::Relaxed);
    }
    fn flush_playback(&self) {
        self.playing.store(false, Ordering::Relaxed);
        self.flushes.fetch_add(1, Ordering::Relaxed);
    }
    fn is_playing(&self) -> bool {
        self.playing.load(Ordering::Relaxed)
    }
}

#[derive(Debug)]
pub(crate) struct BlockingScreen {
    pub(crate) started: Arc<Notify>,
    pub(crate) release: Arc<Notify>,
}

impl ScreenCapture for BlockingScreen {
    fn capture(&self, _max_width: u32, _quality: f32) -> AgentFuture<'_, Option<Vec<u8>>> {
        let started = Arc::clone(&self.started);
        let release = Arc::clone(&self.release);
        Box::pin(async move {
            started.notify_waiters();
            release.notified().await;
            Some(vec![1, 2, 3])
        })
    }
}

#[derive(Debug)]
pub(crate) struct CountingMemoryModel {
    pub(crate) calls: AtomicUsize,
}

impl MemoryModel for CountingMemoryModel {
    fn generate<'a>(&'a self, _model: &'a str, _body: Value) -> ModelFuture<'a> {
        self.calls.fetch_add(1, Ordering::Relaxed);
        Box::pin(async {
            Ok(json!({
                "candidates": [{
                    "content": {
                        "parts": [{ "text": "{\"memories\":[],\"summary\":\"Test summary\"}" }]
                    }
                }]
            }))
        })
    }
}

#[derive(Debug)]
pub(crate) struct FixedStt(pub(crate) &'static str);

impl TalkOverTranscriber for FixedStt {
    fn transcribe(&self, _samples_16k: Vec<f32>) -> AgentFuture<'_, Result<String, String>> {
        let text = self.0.to_owned();
        Box::pin(async move { Ok(text) })
    }
}

pub(crate) struct Harness {
    pub(crate) _scratch: tempfile::TempDir,
    pub(crate) memory: Arc<Memory>,
    pub(crate) factory: Arc<FakeFactory>,
    pub(crate) audio: Arc<FakeAudio>,
    pub(crate) tx: mpsc::Sender<VoiceEvent>,
    pub(crate) agent: AgentHandle,
}

pub(crate) fn spawn_harness(
    headless: bool,
    screen: Option<Arc<dyn ScreenCapture>>,
    memory_model: Option<Arc<dyn MemoryModel>>,
) -> Harness {
    let scratch = tempfile::tempdir().unwrap();
    let home = FridayHome::resolve_with(scratch.path().to_str(), None).unwrap();
    let settings = Arc::new(Settings::load(&home, BTreeMap::new()).unwrap());
    let memory = Arc::new(Memory::new(home.path()));
    let (tx, rx) = mpsc::channel(32);
    let factory = FakeFactory::new(rx);
    let audio = Arc::new(FakeAudio::default());
    let factory_dyn: Arc<dyn SessionFactory> = factory.clone();
    let audio_dyn: Arc<dyn AudioDevice> = audio.clone();
    let mut deps = AgentDeps::headless(settings, Arc::clone(&memory), factory_dyn);
    deps.audio = audio_dyn;
    deps.transcriber = Arc::new(FixedStt("Stop, what is two plus two?"));
    if let Some(cap) = screen {
        deps.screen = cap;
    }
    deps.memory_model = memory_model;
    let config = if headless {
        AgentConfig::headless(current_platform())
    } else {
        AgentConfig::interactive(current_platform())
    };
    let agent = AgentHandle::spawn(config, deps);
    Harness {
        _scratch: scratch,
        memory,
        factory,
        audio,
        tx,
        agent,
    }
}

pub(crate) fn loud_pcm(bytes: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(bytes);
    for idx in 0..(bytes / 2) {
        let sample: i16 = if (idx / 8) % 2 == 0 { 9_000 } else { -9_000 };
        out.extend_from_slice(&sample.to_le_bytes());
    }
    out
}
