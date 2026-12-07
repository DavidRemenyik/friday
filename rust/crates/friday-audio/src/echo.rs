use std::{ffi::c_int, ptr::NonNull};

use crate::CaptureFrame;

#[repr(C)]
struct RawEcho {
    _opaque: [u8; 0],
}

unsafe extern "C" {
    fn webrtc_aec3_create(rate: c_int) -> *mut RawEcho;
    fn webrtc_aec3_destroy(handle: *mut RawEcho);
    fn webrtc_aec3_process(
        handle: *mut RawEcho,
        reference: *const f32,
        microphone: *const f32,
        output: *mut f32,
    ) -> c_int;
}

#[derive(Debug, thiserror::Error)]
pub enum EchoError {
    #[error("could not initialize the vendored AEC3 processor")]
    Initialize,
    #[error("AEC3 returned error {0}")]
    Process(c_int),
}

/// Owns the vendored mono WebRTC processor with the high-pass filter enabled.
#[derive(Debug)]
pub struct EchoCanceller(NonNull<RawEcho>);

impl EchoCanceller {
    pub fn new() -> Result<Self, EchoError> {
        const RATE: c_int = 16_000;
        const _: () = assert!(RATE as u32 == crate::CAPTURE_RATE);
        const _: () = assert!(size_of::<CaptureFrame>() == RATE as usize / 100 * size_of::<f32>());
        // SAFETY: 16 kHz is a supported mono rate; the C constructor returns an owned handle or null.
        let handle = unsafe { webrtc_aec3_create(RATE) };
        NonNull::new(handle).map(Self).ok_or(EchoError::Initialize)
    }

    pub fn process(
        &mut self,
        reference: &CaptureFrame,
        microphone: &CaptureFrame,
    ) -> Result<CaptureFrame, EchoError> {
        let mut output: CaptureFrame = [0.0; 160];
        // SAFETY: the live handle is exclusively borrowed; all three arrays hold one 160-sample
        // frame, output is disjoint from the inputs, and the C wrapper retains no sample pointers.
        let code = unsafe {
            webrtc_aec3_process(
                self.0.as_ptr(),
                reference.as_ptr(),
                microphone.as_ptr(),
                output.as_mut_ptr(),
            )
        };
        if code == 0 {
            Ok(output)
        } else {
            Err(EchoError::Process(code))
        }
    }
}

impl Drop for EchoCanceller {
    fn drop(&mut self) {
        // SAFETY: this is the unique owner of the handle returned by create, dropped exactly once.
        unsafe { webrtc_aec3_destroy(self.0.as_ptr()) };
    }
}
