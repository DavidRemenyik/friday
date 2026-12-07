#![cfg(target_os = "macos")]

use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use friday_core::voice::{
    LiveOptions, LiveSession, OUTPUT_SAMPLE_RATE, PCM_BYTES_PER_SAMPLE, VoiceEvent, VoiceInput,
    VoiceSession,
};
use friday_core::{Account, FridayHome, Settings};
use friday_setup::config::LIVE_MODEL;
use friday_setup::platform::Platform;
use friday_setup::prompts::{FridayContext, LanguageConfig, friday};
use friday_setup::tools::{DeclarationOptions, declarations};

#[tokio::test(flavor = "multi_thread")]
#[ignore = "Mac-only real cloud probe; requires an isolated signed-in FRIDAY_HOME"]
async fn real_text_turn_receives_transcript_and_audio() -> Result<(), &'static str> {
    let home = FridayHome::resolve_scratch().map_err(|_| "scratch home unavailable")?;
    let settings =
        Arc::new(Settings::load(&home, BTreeMap::new()).map_err(|_| "settings unavailable")?);
    let account = Arc::new(
        Account::from_home_and_settings(&home, Arc::clone(&settings))
            .map_err(|_| "account unavailable")?,
    );
    if !account.is_signed_in() || !account.state().is_sealed_gateway() {
        return Err("signed-in sealed gateway required");
    }
    let instruction = friday(&FridayContext {
        platform: Platform::Mac,
        chat: false,
        language: LanguageConfig {
            app_language_code: "en",
            ..LanguageConfig::default()
        },
        core: "",
        recent_sessions: &[],
        procedures: &[],
        date: "",
        screens: "",
        skill_blocks: &[],
    });
    let options = LiveOptions::from_settings(
        &settings,
        instruction,
        declarations(&DeclarationOptions::voice(Platform::Mac)),
    );
    let mut session = LiveSession::open(account, options);
    let stats = tokio::time::timeout(Duration::from_secs(17), measure(&mut session)).await;
    tokio::time::timeout(Duration::from_secs(2), session.close())
        .await
        .map_err(|_| "close deadline exceeded")?;
    let stats = stats.map_err(|_| "turn deadline exceeded")??;
    println!(
        "LIVE_PROOF status=OK model={} first_audio_ms={} audio_frames={} audio_duration_ms={} transcript_length={}",
        LIVE_MODEL,
        stats.first_audio_ms,
        stats.frames,
        stats.samples * 1_000 / u64::from(OUTPUT_SAMPLE_RATE),
        stats.transcript_length
    );
    Ok(())
}

struct Stats {
    first_audio_ms: u128,
    frames: u64,
    samples: u64,
    transcript_length: usize,
}

async fn measure(session: &mut LiveSession) -> Result<Stats, &'static str> {
    if session.next_event().await != Some(VoiceEvent::Ready { resumed: false }) {
        return Err("setup did not complete");
    }
    let sent = Instant::now();
    session
        .send(VoiceInput::Text(
            "Say hello in one short sentence.".to_owned(),
        ))
        .map_err(|_| "text turn was not sent")?;
    let mut first_audio_ms = None;
    let mut frames = 0u64;
    let mut samples = 0u64;
    let mut transcript_length = 0usize;
    while let Some(event) = session.next_event().await {
        match event {
            VoiceEvent::Audio(audio) => {
                first_audio_ms.get_or_insert_with(|| sent.elapsed().as_millis());
                frames += 1;
                samples += u64::try_from(audio.len() / PCM_BYTES_PER_SAMPLE)
                    .map_err(|_| "audio length overflow")?;
            }
            VoiceEvent::OutputText(text) => transcript_length += text.chars().count(),
            VoiceEvent::TurnComplete if samples > 0 && transcript_length > 0 => {
                return Ok(Stats {
                    first_audio_ms: first_audio_ms.ok_or("no first audio")?,
                    frames,
                    samples,
                    transcript_length,
                });
            }
            VoiceEvent::TurnComplete | VoiceEvent::Closed(_) | VoiceEvent::Reconnecting => break,
            VoiceEvent::Ready { .. }
            | VoiceEvent::InputText(_)
            | VoiceEvent::UserStoppedSpeaking
            | VoiceEvent::Interrupted
            | VoiceEvent::ToolCalls(_)
            | VoiceEvent::ToolCallsCancelled(_)
            | VoiceEvent::Searched(_) => {}
        }
    }
    Err("turn ended without audio and output transcript")
}
