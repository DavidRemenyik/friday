use std::{
    error::Error,
    num::NonZeroU32,
    process::ExitCode,
    time::{Duration, Instant},
};

use friday_audio::{
    Audio, CAPTURE_RATE, CaptureFrame, DevicePair, EchoCanceller, PLAYBACK_RATE, Resampler,
};

const RATE: usize = CAPTURE_RATE as usize;
const DELAY: usize = RATE * 60 / 1_000;
const WARMUP: usize = RATE * 5;
const FAR: &[u8] = include_bytes!("data/far.pcm");
const NEAR: &[u8] = include_bytes!("data/near.pcm");

fn samples(raw: &[u8]) -> Vec<f32> {
    raw.chunks_exact(2)
        .filter_map(|bytes| <[u8; 2]>::try_from(bytes).ok())
        .map(|bytes| f32::from(i16::from_le_bytes(bytes)) / 32_768.0)
        .collect()
}

fn dot(a: &CaptureFrame, b: &CaptureFrame) -> f64 {
    a.iter()
        .zip(b)
        .map(|(x, y)| f64::from(*x) * f64::from(*y))
        .sum()
}

fn probe() -> Result<String, Box<dyn Error>> {
    let far = samples(FAR);
    let near = samples(NEAR);
    let mut mixed = EchoCanceller::new()?;
    let mut echo_only = EchoCanceller::new()?;
    let mut near_only = EchoCanceller::new()?;
    let mut raw = 0.0;
    let mut residual = 0.0;
    let mut wanted = 0.0;
    let mut kept = 0.0;
    let mut projection = 0.0;
    let mut score_mix = 0.0;
    let mut score_mixed_residual = 0.0;
    let silence = [0.0; 160];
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
        let microphone: CaptureFrame = std::array::from_fn(|i| {
            echo.get(i).copied().unwrap_or_default() + voice.get(i).copied().unwrap_or_default()
        });
        let cleaned = mixed.process(&reference, &microphone)?;
        let no_near = echo_only.process(&reference, &echo)?;
        let no_echo = near_only.process(&silence, &voice)?;
        if (WARMUP..WARMUP + RATE).contains(&frame_start) {
            raw += dot(&echo, &echo);
            residual += dot(&cleaned, &cleaned);
        }
        if frame_start >= WARMUP + RATE {
            let recovered: CaptureFrame = std::array::from_fn(|i| {
                cleaned.get(i).copied().unwrap_or_default()
                    - no_near.get(i).copied().unwrap_or_default()
            });
            let mixed_residual: CaptureFrame = std::array::from_fn(|i| {
                cleaned.get(i).copied().unwrap_or_default()
                    - no_echo.get(i).copied().unwrap_or_default()
            });
            wanted += dot(&no_echo, &no_echo);
            kept += dot(&recovered, &recovered);
            projection += dot(&no_echo, &recovered);
            score_mix += dot(&echo, &echo);
            score_mixed_residual += dot(&mixed_residual, &mixed_residual);
        }
    }
    let suppression = 10.0 * (raw / residual).log10();
    let double_talk = 10.0 * (score_mix / score_mixed_residual).log10();
    let retained = 20.0 * (projection / wanted).abs().log10();
    let correlation = projection / (wanted * kept).sqrt();
    let result = format!(
        "echo_db={suppression:.2} double_talk_error_reduction_db={double_talk:.2} near_gain_db={retained:.2} near_correlation={correlation:.3} warmup_s=5 delay_ms=60"
    );
    if suppression.is_finite()
        && suppression >= 20.0
        && (-6.0..=3.0).contains(&retained)
        && correlation >= 0.70
    {
        Ok(result)
    } else {
        Err(result.into())
    }
}

fn live_probe(input: &str, output: &str) -> Result<String, Box<dyn Error>> {
    let devices = DevicePair::defaults()?.require_ids(input, output)?;
    let audio = Audio::open(&devices)?;
    let far = samples(FAR);
    let capture_rate = NonZeroU32::new(CAPTURE_RATE).ok_or("capture rate")?;
    let playback_rate = NonZeroU32::new(PLAYBACK_RATE).ok_or("playback rate")?;
    let mut upsample = Resampler::new(capture_rate, playback_rate);
    let mut playback = Vec::with_capacity(PLAYBACK_RATE as usize * 8);
    for i in 0..RATE * 8 {
        let sample = far.get(i % far.len()).copied().unwrap_or_default() * 0.5;
        upsample.push(sample, |s| playback.push(s));
    }

    let mut sent = 0usize;
    let warmup_frames = 500usize;
    let measure_frames = 200usize;
    let total_frames = warmup_frames + measure_frames;
    let mut seen = 0usize;
    let mut raw = 0.0_f64;
    let mut residual = 0.0_f64;
    let deadline = Instant::now() + Duration::from_secs(15);

    while seen < total_frames && Instant::now() < deadline {
        if let Some(remaining) = playback.get(sent..)
            && !remaining.is_empty()
        {
            sent += audio.play(remaining)?;
        }
        if let Some(frame) = audio.capture(Duration::from_millis(50))? {
            if seen >= warmup_frames {
                raw += dot(&frame.microphone, &frame.microphone);
                residual += dot(&frame.cleaned, &frame.cleaned);
            }
            seen += 1;
        }
    }

    if seen < total_frames {
        return Err(format!("timed out after {seen}/{total_frames} frames").into());
    }
    if raw <= 1e-6 {
        return Err("no playback signal observed on capture device".into());
    }
    let echo_db = 10.0 * (raw / residual.max(1e-12)).log10();
    let total_samples = f64::from(u32::try_from(measure_frames)?) * 160.0;
    let raw_rms = (raw / total_samples).sqrt();
    let residual_rms = (residual / total_samples).sqrt();
    Ok(format!(
        "echo_db={echo_db:.2} warmup_s=5 measure_s=2 frames={measure_frames} raw_rms={raw_rms:.4} residual_rms={residual_rms:.4}"
    ))
}

fn main() -> ExitCode {
    let mut args = std::env::args().skip(1);
    if args.next().as_deref() == Some("--live") {
        let result = (|| -> Result<String, Box<dyn Error>> {
            let input = args.next().ok_or("missing virtual input device ID")?;
            let output = args.next().ok_or("missing virtual output device ID")?;
            live_probe(&input, &output)
        })();
        return match result {
            Ok(values) => {
                println!("PROBE PASS aec-live {values}");
                ExitCode::SUCCESS
            }
            Err(error) => {
                println!("PROBE FAIL aec-live {error}");
                ExitCode::FAILURE
            }
        };
    }
    match probe() {
        Ok(values) => {
            println!("PROBE PASS aec {values}");
            ExitCode::SUCCESS
        }
        Err(error) => {
            println!("PROBE FAIL aec {error}");
            ExitCode::FAILURE
        }
    }
}
