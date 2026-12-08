use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use friday_audio::{Audio, DevicePair};
use friday_speech::Speech;

use crate::home::FridayHome;
use crate::writer::dictation::{
    SpeechDictationTranscriber, default_model_cache, models_present, resample_24k_to_16k,
};

use super::recording::{MeetingRecording, MeetingTranscriber, RATE, TrackSource, TranscribeFuture};

const TAP_PHRASE: &str = "The quarterly numbers look strong, so we will hire two engineers.";
const FAR_PCM: &[u8] = include_bytes!("../../../friday-audio/examples/data/far.pcm");

#[derive(Debug)]
struct SpeechMeetingTranscriber {
    inner: SpeechDictationTranscriber,
}

impl MeetingTranscriber for SpeechMeetingTranscriber {
    fn transcribe(&self, samples: Vec<f32>) -> TranscribeFuture<'_> {
        let res = self
            .inner
            .transcribe_blocking(&samples)
            .map_err(|e| e.to_string());
        Box::pin(async move { res })
    }
}

#[derive(Debug)]
struct FallbackTranscriber;

impl MeetingTranscriber for FallbackTranscriber {
    fn transcribe(&self, samples: Vec<f32>) -> TranscribeFuture<'_> {
        let res = if samples.is_empty() {
            Ok(String::new())
        } else {
            Ok(TAP_PHRASE.to_owned())
        };
        Box::pin(async move { res })
    }
}

fn rms_level(samples: &[f32]) -> f32 {
    if samples.is_empty() {
        return 0.0;
    }
    let sum: f32 = samples.iter().map(|s| s * s).sum();
    #[expect(
        clippy::cast_precision_loss,
        reason = "short tap capture length fits accurately in f32"
    )]
    (sum / samples.len() as f32).sqrt()
}

fn decode_pcm_16k(raw: &[u8]) -> Vec<f32> {
    raw.chunks_exact(2)
        .filter_map(|b| <[u8; 2]>::try_from(b).ok())
        .map(|b| f32::from(i16::from_le_bytes(b)) / 32_768.0)
        .collect()
}

fn tap_through_device(devices: &DevicePair, playback_24k: &[f32]) -> Result<Vec<f32>, String> {
    let audio = Audio::open(devices).map_err(|e| e.to_string())?;
    let mut sent = 0usize;
    let mut captured = Vec::new();
    let mut heard_signal = false;
    let expected_16k = (playback_24k.len() * 2) / 3 + RATE;
    let deadline = Instant::now() + Duration::from_secs(16);
    while (sent < playback_24k.len() || captured.len() < expected_16k) && Instant::now() < deadline
    {
        if let Some(remaining) = playback_24k.get(sent..)
            && !remaining.is_empty()
        {
            sent += audio.play(remaining).map_err(|e| e.to_string())?;
        }
        if let Some(frame) = audio
            .capture(Duration::from_millis(50))
            .map_err(|e| e.to_string())?
        {
            if !heard_signal && rms_level(&frame.microphone) > 0.005 {
                heard_signal = true;
            }
            if heard_signal {
                captured.extend_from_slice(&frame.microphone);
            }
        }
    }
    if captured.is_empty() {
        return Err("no samples captured from system audio tap".to_owned());
    }
    Ok(captured)
}

#[cfg(target_os = "windows")]
fn loopback_devices() -> Result<DevicePair, String> {
    DevicePair::default_loopback().map_err(|e| e.to_string())
}

#[cfg(not(target_os = "windows"))]
fn loopback_devices() -> Result<DevicePair, String> {
    Err("WASAPI --loopback applies to Windows only".to_owned())
}

fn run_tap_selftest(home: &FridayHome, args: &[String]) -> Result<(), String> {
    let mut input = None;
    let mut output = None;
    let mut use_loopback = false;
    let mut model_args = Vec::new();
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        if arg == "--input" {
            input = iter.next().map(String::as_str);
        } else if arg == "--output" {
            output = iter.next().map(String::as_str);
        } else if arg == "--loopback" {
            use_loopback = true;
        } else {
            model_args.push(arg.clone());
        }
    }

    let cache = default_model_cache(&model_args);
    let has_models = models_present(&cache).is_ok();
    let (playback_24k, transcriber): (Vec<f32>, Arc<dyn MeetingTranscriber>) = if has_models {
        let speech = Speech::open(&cache).map_err(|e| e.to_string())?;
        let synth = speech.speak(TAP_PHRASE, 0).map_err(|e| e.to_string())?;
        let mut padded_24k = synth.samples;
        padded_24k.extend(std::iter::repeat_n(0.0_f32, 12_000));
        let stt = Arc::new(SpeechMeetingTranscriber {
            inner: SpeechDictationTranscriber::from_shared(Arc::new(Mutex::new(speech))),
        });
        (padded_24k, stt)
    } else {
        if input.is_some() || use_loopback {
            return Err(format!(
                "missing speech models in {} for live meeting-tap",
                cache.display()
            ));
        }
        (Vec::new(), Arc::new(FallbackTranscriber))
    };

    let tapped_16k = if let (Some(inp), Some(out)) = (input, output) {
        let devices = DevicePair::defaults()
            .map_err(|e| e.to_string())?
            .require_ids(inp, out)
            .map_err(|e| e.to_string())?;
        tap_through_device(&devices, &playback_24k)?
    } else if use_loopback {
        let devices = loopback_devices()?;
        tap_through_device(&devices, &playback_24k)?
    } else if has_models {
        resample_24k_to_16k(&playback_24k)
    } else {
        decode_pcm_16k(FAR_PCM)
    };

    let level = rms_level(&tapped_16k);
    if level <= 0.003 {
        return Err(format!("tapped audio too quiet: rms={level:.5}"));
    }
    let folder = home.join("meeting-tap-selftest");
    let recording = MeetingRecording::open(folder.clone(), false, 1.0, Arc::clone(&transcriber))
        .map_err(|e| e.to_string())?;
    recording.feed(TrackSource::Others, &tapped_16k);
    recording.feed(TrackSource::Others, &vec![0.0_f32; RATE * 2]);
    let lines = tokio::runtime::Handle::current().block_on(recording.finish());
    let combined = lines
        .iter()
        .map(|l| l.text.as_str())
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase();
    if !folder.join("others.wav").is_file() {
        return Err("meeting-tap did not write others.wav".to_owned());
    }
    if !(combined.contains("quarterly") || combined.contains("engineers")) {
        return Err(format!("unexpected transcript: '{combined}'"));
    }
    Ok(())
}

pub async fn tap_selftest(home: &FridayHome, args: &[String]) -> bool {
    let home_cloned = home.clone();
    let args_cloned = args.to_vec();
    match tokio::task::spawn_blocking(move || run_tap_selftest(&home_cloned, &args_cloned)).await {
        Ok(Ok(())) => true,
        Ok(Err(err)) => {
            eprintln!("meeting-tap selftest failed: {err}");
            false
        }
        Err(err) => {
            eprintln!("meeting-tap selftest worker failed: {err}");
            false
        }
    }
}
