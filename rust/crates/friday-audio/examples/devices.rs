use std::{
    error::Error,
    f64::consts::TAU,
    process::ExitCode,
    time::{Duration, Instant},
};

use friday_audio::{Audio, CAPTURE_RATE, DevicePair, PLAYBACK_RATE};
use num_traits::ToPrimitive;

const TONE: u32 = 997;

enum Mode {
    Pair { input: String, output: String },
    Loopback { played_hz: u32 },
}

fn parse_args() -> Result<Mode, Box<dyn Error>> {
    let mut args = std::env::args().skip(1);
    let Some(first) = args.next() else {
        return Err(
            "refusing to open unverified endpoints; supply the virtual input and output device IDs"
                .into(),
        );
    };
    if first == "--loopback" {
        let mut played_hz = TONE;
        while let Some(arg) = args.next() {
            if arg == "--tone" {
                let raw = args.next().ok_or("missing frequency after --tone")?;
                played_hz = raw.parse()?;
            } else {
                return Err(format!("unknown argument: {arg}").into());
            }
        }
        return Ok(Mode::Loopback { played_hz });
    }
    let output = args.next().ok_or("missing virtual output device ID")?;
    Ok(Mode::Pair {
        input: first,
        output,
    })
}

fn run_tone_probe(devices: &DevicePair, played_hz: u32) -> Result<String, Box<dyn Error>> {
    let audio = Audio::open(devices)?;
    let angle = std::f32::consts::TAU * played_hz.to_f32().ok_or("tone frequency")?
        / PLAYBACK_RATE.to_f32().ok_or("playback sample rate")?;
    let tone: Vec<_> = (0..PLAYBACK_RATE * 2)
        .map(|n| {
            if played_hz == 0 {
                0.0
            } else {
                0.25 * (n.to_f32().unwrap_or_default() * angle).sin()
            }
        })
        .collect();
    if audio.play(&tone)? != tone.len() {
        return Err("could not queue the full tone".into());
    }

    let deadline = Instant::now() + Duration::from_secs(8);
    let mut samples = Vec::new();
    let window = usize::try_from(CAPTURE_RATE / 2)?;
    let mut best: Option<(u32, f64)> = None;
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
            if best.is_none_or(|(_, prev)| amplitude > prev) {
                best = Some((hz, amplitude));
            }
            if hz.abs_diff(TONE) <= 2 && amplitude >= 0.06 {
                return Ok(format!(
                    "played_hz={played_hz} captured_hz={hz} amplitude={amplitude:.3} samples={}",
                    samples.len()
                ));
            }
            samples.clear();
        }
    }
    match best {
        Some((hz, amplitude)) => Err(format!(
            "expected {TONE} Hz tone not detected (played_hz={played_hz} best_hz={hz} amplitude={amplitude:.3})"
        )
        .into()),
        None => Err("virtual monitor did not return the expected tone".into()),
    }
}

#[cfg(target_os = "windows")]
fn loopback_probe(played_hz: u32) -> Result<String, Box<dyn Error>> {
    let devices = DevicePair::default_loopback()?;
    run_tone_probe(&devices, played_hz)
}

#[cfg(not(target_os = "windows"))]
fn loopback_probe(_played_hz: u32) -> Result<String, Box<dyn Error>> {
    Err("WASAPI loopback probe applies to Windows only".into())
}

fn main() -> ExitCode {
    match parse_args() {
        Ok(Mode::Pair { input, output }) => {
            let result = DevicePair::defaults()
                .map_err(Box::<dyn Error>::from)
                .and_then(|devices| devices.require_ids(&input, &output).map_err(Into::into))
                .and_then(|devices| run_tone_probe(&devices, TONE));
            match result {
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
        Ok(Mode::Loopback { played_hz }) => match loopback_probe(played_hz) {
            Ok(values) => {
                println!("PROBE PASS devices-loopback {values}");
                ExitCode::SUCCESS
            }
            Err(error) => {
                println!("PROBE FAIL devices-loopback {error}");
                ExitCode::FAILURE
            }
        },
        Err(error) => {
            println!("PROBE FAIL devices {error}");
            ExitCode::FAILURE
        }
    }
}
