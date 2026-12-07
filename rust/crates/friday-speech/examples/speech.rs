use std::{
    error::Error,
    num::NonZeroU32,
    path::{Path, PathBuf},
    process::ExitCode,
    time::Instant,
};

use friday_audio::{CAPTURE_RATE, Resampler};
use friday_speech::{OUTPUT_RATE, Speech};

#[path = "speech/memory.rs"]
mod memory;

const ENGLISH: &str = "The little brown dog ran across the garden.";
const NORWEGIAN: &str = "Jeg liker å gå tur i skogen.";

fn normalized(text: &str) -> Vec<String> {
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|word| !word.is_empty())
        .map(str::to_owned)
        .collect()
}

fn recognize(speech: &mut Speech, pcm: &[f32]) -> Result<String, Box<dyn Error>> {
    let mut segments = speech.accept(pcm)?;
    segments.extend(speech.finish()?);
    Ok(segments.join(" "))
}

fn norwegian(speech: &mut Speech, file: &Path) -> Result<(String, bool), Box<dyn Error>> {
    let mut reader = hound::WavReader::open(file)?;
    let format = reader.spec();
    if format.sample_rate != CAPTURE_RATE
        || format.channels != 1
        || format.bits_per_sample != 16
        || format.sample_format != hound::SampleFormat::Int
    {
        return Err("Norwegian fixture must be mono 16 kHz 16-bit PCM WAV".into());
    }
    let pcm = reader
        .samples::<i16>()
        .map(|n| n.map(|n| f32::from(n) / 32_768.0))
        .collect::<Result<Vec<_>, _>>()?;
    let heard = recognize(speech, &pcm)?;
    let matched = normalized(&heard) == normalized(NORWEGIAN);
    Ok((heard, matched))
}

fn duration(count: usize, rate: u32) -> Result<f64, Box<dyn Error>> {
    Ok(f64::from(u32::try_from(count)?) / f64::from(rate))
}

fn probe() -> Result<String, Box<dyn Error>> {
    let mut args = std::env::args_os().skip(1);
    let root = PathBuf::from(args.next().ok_or("supply a model cache directory")?);
    let mut speech = Speech::open(&root)?;
    let start = Instant::now();
    let generated = speech.speak(ENGLISH, 0)?;
    let tts = start.elapsed().as_secs_f64() / duration(generated.samples.len(), OUTPUT_RATE)?;

    let from = NonZeroU32::new(OUTPUT_RATE).ok_or("invalid TTS sample rate")?;
    let to = NonZeroU32::new(CAPTURE_RATE).ok_or("invalid STT sample rate")?;
    let mut converter = Resampler::new(from, to);
    let mut pcm = Vec::with_capacity(generated.samples.len());
    for sample in generated.samples {
        converter.push(sample, |sample| pcm.push(sample));
    }
    let start = Instant::now();
    let heard = recognize(&mut speech, &pcm)?;
    let stt = start.elapsed().as_secs_f64() / duration(pcm.len(), CAPTURE_RATE)?;
    if normalized(&heard) != normalized(ENGLISH) {
        return Err(format!("English expected {ENGLISH:?}, got {heard:?}").into());
    }
    let norwegian = match args.next() {
        Some(path) => {
            let (heard, matched) = norwegian(&mut speech, Path::new(&path))?;
            format!("match={matched} heard={heard:?}")
        }
        None => "skipped:no_fixture".into(),
    };
    Ok(format!(
        "first_audio_ms={:.1} tts_rtf={tts:.3} stt_vad_rtf={stt:.3} peak_rss_kib={} english={heard:?} norwegian={norwegian}",
        generated.first_audio.as_secs_f64() * 1_000.0,
        memory::peak_kib()?
    ))
}

fn main() -> ExitCode {
    match probe() {
        Ok(values) => {
            println!("PROBE PASS speech {values}");
            ExitCode::SUCCESS
        }
        Err(error) => {
            println!("PROBE FAIL speech {error}");
            ExitCode::FAILURE
        }
    }
}
