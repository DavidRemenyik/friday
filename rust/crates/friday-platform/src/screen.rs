use crate::{DisplayId, PlatformError, Rect};

#[derive(Debug, Clone, PartialEq)]
pub struct Display {
    pub id: DisplayId,
    pub name: String,
    pub bounds: Rect,
    /// Device pixels per desktop pixel.
    pub scale: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CaptureRequest {
    /// `None` captures the display under the pointer, or the first display
    /// where the system does not tell apps where the pointer is.
    pub display: Option<DisplayId>,
    pub cursor: bool,
}

/// One captured display, 8-bit RGBA rows from the top.
#[derive(Clone, PartialEq)]
pub struct Frame {
    pub display: DisplayId,
    pub bounds: Rect,
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

impl std::fmt::Debug for Frame {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Frame")
            .field("display", &self.display)
            .field("bounds", &self.bounds)
            .field("width", &self.width)
            .field("height", &self.height)
            .field("rgba_len", &self.rgba.len())
            .finish()
    }
}

/// Seeing the screen. Calls may block; run them off the UI thread.
pub trait Screen: Send + Sync {
    fn displays(&self) -> Result<Vec<Display>, PlatformError>;
    fn capture(&self, request: CaptureRequest) -> Result<Frame, PlatformError>;
}
