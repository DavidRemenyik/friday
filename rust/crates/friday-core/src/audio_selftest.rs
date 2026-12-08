use std::num::NonZeroU32;
use std::time::{Duration, Instant};

use friday_audio::{
    Audio, CAPTURE_RATE, CaptureFrame, DevicePair, EchoCanceller, PLAYBACK_RATE, Resampler,
};

use crate::agent::{TalkOverListener, f32_to_pcm_le16};

const RATE: usize = CAPTURE_RATE as usize;
const DELAY: usize = RATE * 60 / 1_000;
const WARMUP: usize = RATE * 5;
const FAR_PCM: &[u8] = include_bytes!("../../friday-audio/examples/data/far.pcm");
const NEAR_PCM: &[u8] = include_bytes!("../../friday-audio/examples/data/near.pcm");
const SPOKEN: &str = "Here is a longer answer, so the echo canceller can learn this room. I keep talking for several seconds, and the microphone should not hear me at all.";

fn decode_pcm(raw: &[u8]) -> Vec<f32> {
    raw.chunks_exact(2)
        .filter_map(|b| <[u8; 2]>::try_from(b).ok())
        .map(|b| f32::from(i16::from_le_bytes(b)) / 32_768.0)
        .collect()
}

fn dot(a: &CaptureFrame, b: &CaptureFrame) -> f64 {
    a.iter()
        .zip(b)
        .map(|(x, y)| f64::from(*x) * f64::from(*y))
        .sum()
}

fn run_offline_aec_and_talk_over() -> Result<(), String> {
    let far = decode_pcm(FAR_PCM);
    let near = decode_pcm(NEAR_PCM);
    let mut mixed = EchoCanceller::new().map_err(|e| e.to_string())?;
    let mut echo_only = EchoCanceller::new().map_err(|e| e.to_string())?;
    let mut near_only = EchoCanceller::new().map_err(|e| e.to_string())?;
    let mut raw = 0.0_f64;
    let mut residual = 0.0_f64;
    let mut wanted = 0.0_f64;
    let mut kept = 0.0_f64;
    let mut projection = 0.0_f64;
    let mut echo_only_pcm = Vec::new();
    let mut over_her_pcm = Vec::new();
    let silence = [0.0_f32; 160];

    for frame_start in (0..WARMUP + RATE * 3).step_by(160) {
        let render = |n: usize| far.get(n % far.len()).copied().unwrap_or_default();
        let reference: CaptureFrame = std::array::from_fn(|i| render(frame_start + i));
        let echo: CaptureFrame = std::array::from_fn(|i| {
            (frame_start + i)
                .checked_sub(DELAY)
                .map_or(0.0, |n| 0.45 * render(n))
        });
        let voice: CaptureFrame = std::array::from_fn(|i| {
            (frame_start + i)
                .checked_sub(WARMUP + RATE)
                .and_then(|n| near.get(n))
                .copied()
                .unwrap_or_default()
                * 0.40
        });
        let mic: CaptureFrame = std::array::from_fn(|i| {
            echo.get(i).copied().unwrap_or_default() + voice.get(i).copied().unwrap_or_default()
        });
        let cleaned = mixed.process(&reference, &mic).map_err(|e| e.to_string())?;
        let no_near = echo_only
            .process(&reference, &echo)
            .map_err(|e| e.to_string())?;
        let no_echo = near_only
            .process(&silence, &voice)
            .map_err(|e| e.to_string())?;
        if (WARMUP..WARMUP + RATE).contains(&frame_start) {
            raw += dot(&echo, &echo);
            residual += dot(&cleaned, &cleaned);
            echo_only_pcm.extend_from_slice(&f32_to_pcm_le16(&cleaned));
        }
        if frame_start >= WARMUP + RATE {
            let recovered: CaptureFrame = std::array::from_fn(|i| {
                cleaned.get(i).copied().unwrap_or_default()
                    - no_near.get(i).copied().unwrap_or_default()
            });
            wanted += dot(&no_echo, &no_echo);
            kept += dot(&recovered, &recovered);
            projection += dot(&no_echo, &recovered);
            over_her_pcm.extend_from_slice(&f32_to_pcm_le16(&cleaned));
        }
    }

    let suppression = 10.0 * (raw / residual.max(1e-12)).log10();
    let retained = 20.0 * (projection / wanted.max(1e-12)).abs().log10();
    let correlation = projection / (wanted * kept).sqrt().max(1e-12);
    if !suppression.is_finite()
        || suppression < 20.0
        || !(-6.0..=3.0).contains(&retained)
        || correlation < 0.70
    {
        return Err(format!(
            "offline AEC failed: echo_db={suppression:.2} near_gain_db={retained:.2} corr={correlation:.3}"
        ));
    }

    let mut echo_listener = TalkOverListener::default();
    let mut echo_windows = 0usize;
    for chunk in echo_only_pcm.chunks(3_200) {
        if echo_listener.add(chunk).is_some() {
            echo_windows = echo_windows.saturating_add(1);
        }
    }
    if echo_windows != 0 {
        return Err(format!(
            "talk-over false alarm on echo-only audio: {echo_windows} loud windows"
        ));
    }

    let mut over_listener = TalkOverListener::default();
    let mut caught = false;
    for chunk in over_her_pcm.chunks(3_200) {
        if over_listener.add(chunk).is_some()
            && over_listener.confirm("Stop, what is two plus two?", SPOKEN)
        {
            caught = true;
            break;
        }
    }
    if !caught {
        return Err("talk-over listener did not catch speech over playback".to_owned());
    }
    Ok(())
}

fn run_virtual_device_probe(input: &str, output: &str) -> Result<(), String> {
    let devices = DevicePair::defaults()
        .map_err(|e| e.to_string())?
        .require_ids(input, output)
        .map_err(|e| e.to_string())?;
    let audio = Audio::open(&devices).map_err(|e| e.to_string())?;
    let far = decode_pcm(FAR_PCM);
    let capture_rate = NonZeroU32::new(CAPTURE_RATE).ok_or("capture rate")?;
    let playback_rate = NonZeroU32::new(PLAYBACK_RATE).ok_or("playback rate")?;
    let mut upsample = Resampler::new(capture_rate, playback_rate);
    let mut playback = Vec::with_capacity(PLAYBACK_RATE as usize * 8);
    for i in 0..RATE * 8 {
        let sample = far.get(i % far.len()).copied().unwrap_or_default() * 0.5;
        upsample.push(sample, |s| playback.push(s));
    }
    let mut sent = 0usize;
    let total_frames = 200usize;
    let mut seen = 0usize;
    let mut heard_signal = false;
    let mut raw = 0.0_f64;
    let mut residual = 0.0_f64;
    let mut speech_chunks = 0usize;
    let deadline = Instant::now() + Duration::from_secs(15);

    while seen < total_frames && Instant::now() < deadline {
        if let Some(remaining) = playback.get(sent..)
            && !remaining.is_empty()
        {
            sent += audio.play(remaining).map_err(|e| e.to_string())?;
        }
        if let Some(frame) = audio
            .capture(Duration::from_millis(50))
            .map_err(|e| e.to_string())?
        {
            let frame_energy = dot(&frame.microphone, &frame.microphone);
            let rms = (frame_energy / 160.0).sqrt();
            if !heard_signal && rms > 0.003 {
                heard_signal = true;
            }
            if heard_signal {
                if rms > 0.003 {
                    speech_chunks = speech_chunks.saturating_add(1);
                }
                raw += frame_energy;
                residual += dot(&frame.cleaned, &frame.cleaned);
                seen += 1;
            }
        }
    }
    if seen < total_frames {
        return Err(format!("virtual audio timed out at {seen}/{total_frames}"));
    }
    let bytes = seen.saturating_mul(320);
    if raw <= 1e-6 || speech_chunks < 10 || bytes <= 40_000 {
        return Err(format!(
            "virtual capture signal too weak (speech_chunks={speech_chunks}, bytes={bytes})"
        ));
    }
    let _echo_db = 10.0 * (raw / residual.max(1e-12)).log10();
    Ok(())
}

pub fn selftest(args: &[String]) -> bool {
    if let Err(err) = run_offline_aec_and_talk_over() {
        eprintln!("audio selftest: {err}");
        return false;
    }
    let mut input = None;
    let mut output = None;
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        if arg == "--input" {
            input = iter.next().map(String::as_str);
        } else if arg == "--output" {
            output = iter.next().map(String::as_str);
        }
    }
    if let (Some(inp), Some(out)) = (input, output)
        && let Err(err) = run_virtual_device_probe(inp, out)
    {
        eprintln!("audio selftest (virtual device): {err}");
        return false;
    }
    true
}
