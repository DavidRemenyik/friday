mod device;
mod echo;
mod resample;
mod timeline;

pub use device::{Audio, AudioError, Captured, DevicePair};
pub use echo::{EchoCanceller, EchoError};
pub use resample::Resampler;

pub const CAPTURE_RATE: u32 = 16_000;
pub const PLAYBACK_RATE: u32 = 24_000;

/// Ten milliseconds of normalized, mono 16 kHz PCM.
pub type CaptureFrame = [f32; 160];
