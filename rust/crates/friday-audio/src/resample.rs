use std::num::NonZeroU32;

use num_traits::ToPrimitive;

/// Streaming mono rate conversion. Fractional phase and the previous sample persist between calls.
#[derive(Debug)]
pub struct Resampler {
    input: u64,
    output: u64,
    phase: u64,
    previous: Option<f32>,
    filtered: f32,
    alpha: f32,
}

impl Resampler {
    pub fn new(input: NonZeroU32, output: NonZeroU32) -> Self {
        let input = u64::from(input.get());
        let output = u64::from(output.get());
        let ratio = output.to_f32().unwrap_or(1.0) / input.to_f32().unwrap_or(1.0);
        let alpha = if input <= output {
            1.0
        } else {
            1.0 - (-std::f32::consts::PI * 0.9 * ratio).exp()
        };
        Self {
            input,
            output,
            phase: input,
            previous: None,
            filtered: 0.0,
            alpha,
        }
    }

    pub fn push(&mut self, sample: f32, mut emit: impl FnMut(f32)) {
        let Some(previous) = self.previous else {
            self.previous = Some(sample);
            self.filtered = sample;
            emit(sample);
            return;
        };
        self.filtered += self.alpha * (sample - self.filtered);
        let sample = self.filtered;
        while self.phase <= self.output {
            let fraction = self.phase.to_f32().unwrap_or(0.0) / self.output.to_f32().unwrap_or(1.0);
            emit(previous + (sample - previous) * fraction);
            self.phase += self.input;
        }
        self.phase -= self.output;
        self.previous = Some(sample);
    }
}
