use std::{
    error::Error,
    f64::consts::TAU,
    process::ExitCode,
    time::{Duration, Instant},
};

use friday_audio::{Audio, CAPTURE_RATE, DevicePair, PLAYBACK_RATE};
use num_traits::ToPrimitive;

const TONE: u32 = 997;

fn probe() -> Result<String, Box<dyn Error>> {
    let mut args = std::env::args().skip(1);
    let devices = DevicePair::defaults()?;
    let input = args.next().ok_or(
        "refusing to open unverified endpoints; supply the virtual input and output device IDs",
    )?;
    let output = args.next().ok_or("missing virtual output device ID")?;
    let devices = devices.require_ids(&input, &output)?;
    let audio = Audio::open(&devices)?;
    let angle = std::f32::consts::TAU * TONE.to_f32().ok_or("tone frequency")?
        / PLAYBACK_RATE.to_f32().ok_or("playback sample rate")?;
    let tone: Vec<_> = (0..PLAYBACK_RATE * 2)
        .map(|n| 0.25 * (n.to_f32().unwrap_or_default() * angle).sin())
        .collect();
    if audio.play(&tone)? != tone.len() {
        return Err("could not queue the full tone".into());
    }

    let deadline = Instant::now() + Duration::from_secs(8);
    let mut samples = Vec::new();
    let window = usize::try_from(CAPTURE_RATE / 2)?;
    while Instant::now() < deadline {
        if let Some(frame) = audio.capture(Duration::from_millis(100))? {
            samples.extend(frame.microphone);
        }
        if samples.len() >= window {
            let power = |hz: u32| {
                let angle = TAU * f64::from(hz) / f64::from(CAPTURE_RATE);
                let mut phase = 0.0_f64;
                let (re, im) = samples.iter().fold((0.0_f64, 0.0_f64), |(re, im), x| {
                    let (sin, cos) = phase.sin_cos();
                    phase += angle;
                    (re + f64::from(*x) * cos, im + f64::from(*x) * sin)
                });
                re.hypot(im)
            };
            let (hz, magnitude) = (800..=1_200)
                .map(|hz| (hz, power(hz)))
                .max_by(|a, b| a.1.total_cmp(&b.1))
                .ok_or("no frequency bins")?;
            let amplitude = 2.0 * magnitude / samples.len().to_f64().ok_or("capture length")?;
            if hz.abs_diff(TONE) <= 2 && amplitude >= 0.06 {
                return Ok(format!(
                    "played_hz={TONE} captured_hz={hz} amplitude={amplitude:.3} samples={}",
                    samples.len()
                ));
            }
            samples.clear();
        }
    }
    Err("virtual monitor did not return the expected tone".into())
}

fn main() -> ExitCode {
    match probe() {
        Ok(values) => {
            println!("PROBE PASS devices {values}");
            ExitCode::SUCCESS
        }
        Err(error) => {
            println!("PROBE FAIL devices {error}");
            ExitCode::FAILURE
        }
    }
}
