use crate::{DisplayId, PlatformError, Rect};

#[derive(Debug, Clone, PartialEq)]
pub struct Display {
    pub id: DisplayId,
    pub name: String,
    pub bounds: Rect,
    /// Device pixels per desktop pixel.
    pub scale: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum OwnWindows {
    /// Exclude Friday's own overlay/private windows from the screenshot.
    #[default]
    Exclude,
    /// Include Friday's own windows in the screenshot.
    Include,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CaptureRequest {
    /// `None` captures the display under the pointer, or the first display
    /// where the system does not tell apps where the pointer is.
    pub display: Option<DisplayId>,
    pub cursor: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CaptureOptions {
    pub display: Option<DisplayId>,
    pub cursor: bool,
    pub own_windows: OwnWindows,
}

impl CaptureOptions {
    pub const fn from_request(request: CaptureRequest, own_windows: OwnWindows) -> Self {
        Self {
            display: request.display,
            cursor: request.cursor,
            own_windows,
        }
    }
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

    fn capture(&self, request: CaptureRequest) -> Result<Frame, PlatformError> {
        self.capture_with(CaptureOptions::from_request(request, OwnWindows::Include))
    }

    fn capture_with(&self, options: CaptureOptions) -> Result<Frame, PlatformError>;

    fn pointer_display(&self) -> Result<Option<DisplayId>, PlatformError> {
        Ok(None)
    }

    fn pointer_position(&self) -> Result<Option<(f64, f64)>, PlatformError> {
        Ok(None)
    }
}
