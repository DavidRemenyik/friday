use std::collections::BTreeMap;
use std::mem::size_of;

use friday_platform::{Display, DisplayId, PlatformError, Rect};
use windows::Win32::Foundation::{LPARAM, POINT, RECT};
use windows::Win32::Graphics::Gdi::{
    EnumDisplayMonitors, GetMonitorInfoW, HDC, HMONITOR, MONITOR_DEFAULTTONEAREST, MONITORINFO,
    MONITORINFOEXW, MonitorFromPoint,
};
use windows::Win32::UI::HiDpi::{
    DPI_AWARENESS_CONTEXT, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, SetThreadDpiAwarenessContext,
};
use windows::core::{BOOL, Error};

use crate::win_error;

#[derive(Debug)]
pub(crate) struct DpiContext(DPI_AWARENESS_CONTEXT);

impl DpiContext {
    pub(crate) fn physical() -> Result<Self, PlatformError> {
        // SAFETY: [FFI contract] This is a predefined DPI context; the OS returns the old context.
        let previous =
            unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
        if previous.0.is_null() {
            return Err(win_error("set physical DPI context", Error::from_thread()));
        }
        Ok(Self(previous))
    }
}

impl Drop for DpiContext {
    fn drop(&mut self) {
        // SAFETY: [FFI contract] The old context was returned on this thread, and the guard is !Send.
        let _previous = unsafe { SetThreadDpiAwarenessContext(self.0) };
    }
}

#[derive(Debug)]
pub(crate) struct Monitor {
    pub(crate) display: Display,
    pub(crate) rect: RECT,
    pub(crate) handle: HMONITOR,
}

pub(crate) fn monitors() -> Result<Vec<Monitor>, PlatformError> {
    let mut handles = Vec::<HMONITOR>::new();
    // SAFETY: [Pointer lifetime] Enumeration calls collect synchronously with a unique live Vec.
    let enumerated = unsafe {
        EnumDisplayMonitors(
            None,
            None,
            Some(collect),
            LPARAM(isize::from_ne_bytes(
                std::ptr::from_mut(&mut handles)
                    .expose_provenance()
                    .to_ne_bytes(),
            )),
        )
    };
    if !enumerated.as_bool() {
        return Err(win_error("enumerate displays", Error::from_thread()));
    }
    if handles.is_empty() {
        return Err(PlatformError::unsupported(
            "screen",
            "no monitors in this desktop session",
        ));
    }
    let mut displays = BTreeMap::new();
    for handle in handles {
        let monitor = describe(handle)?;
        if displays.insert(monitor.display.id.0, monitor).is_some() {
            return Err(PlatformError::failed(
                "enumerate displays",
                "display ID collision",
            ));
        }
    }
    Ok(displays.into_values().collect())
}

unsafe extern "system" fn collect(handle: HMONITOR, _: HDC, _: *mut RECT, context: LPARAM) -> BOOL {
    let handles = std::ptr::with_exposed_provenance_mut::<Vec<HMONITOR>>(usize::from_ne_bytes(
        context.0.to_ne_bytes(),
    ));
    // SAFETY: [Pointer lifetime/aliasing] EnumDisplayMonitors serially calls this with our live Vec.
    unsafe { &mut *handles }.push(handle);
    BOOL(1)
}

fn describe(handle: HMONITOR) -> Result<Monitor, PlatformError> {
    let mut info = MONITORINFOEXW::default();
    info.monitorInfo.cbSize = u32::try_from(size_of::<MONITORINFOEXW>())
        .map_err(|error| PlatformError::failed("monitor info size", error))?;
    // SAFETY: [Buffer layout] MONITORINFOEXW starts with MONITORINFO; cbSize describes the allocation.
    let read =
        unsafe { GetMonitorInfoW(handle, std::ptr::from_mut(&mut info).cast::<MONITORINFO>()) };
    if !read.as_bool() {
        return Err(win_error("read monitor info", Error::from_thread()));
    }
    let units = info
        .szDevice
        .split(|unit| *unit == 0)
        .next()
        .unwrap_or_default();
    let name = String::from_utf16_lossy(units);
    let id = name.bytes().fold(2_166_136_261_u32, |hash, byte| {
        (hash ^ u32::from(byte)).wrapping_mul(16_777_619)
    });
    let rect = info.monitorInfo.rcMonitor;
    let display = Display {
        id: DisplayId(id),
        name,
        bounds: Rect {
            x: f64::from(rect.left),
            y: f64::from(rect.top),
            width: f64::from(rect.right.saturating_sub(rect.left)),
            height: f64::from(rect.bottom.saturating_sub(rect.top)),
        },
        scale: 1.0,
    };
    Ok(Monitor {
        display,
        rect,
        handle,
    })
}

pub(crate) fn under_cursor() -> Result<HMONITOR, PlatformError> {
    use windows::Win32::UI::WindowsAndMessaging::GetCursorPos;
    let mut position = POINT::default();
    // SAFETY: [Buffer layout] GetCursorPos writes a POINT into an initialized local.
    unsafe { GetCursorPos(&raw mut position) }
        .map_err(|error| win_error("read cursor position", error))?;
    // SAFETY: [FFI contract] The point is in desktop pixels and the flag is documented.
    Ok(unsafe { MonitorFromPoint(position, MONITOR_DEFAULTTONEAREST) })
}
