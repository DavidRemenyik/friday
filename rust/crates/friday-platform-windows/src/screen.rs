use std::mem::size_of;

use friday_platform::{CaptureOptions, Display, DisplayId, Frame, PlatformError, Screen};
use windows::Win32::Foundation::RECT;
use windows::Win32::Graphics::Gdi::{
    BI_RGB, BITMAPINFO, BitBlt, CAPTUREBLT, CreateCompatibleBitmap, CreateCompatibleDC,
    DIB_RGB_COLORS, DeleteDC, DeleteObject, GetDC, GetDIBits, HBITMAP, HDC, HGDIOBJ, ROP_CODE,
    ReleaseDC, SRCCOPY, SelectObject,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CURSOR_SHOWING, CURSORINFO, DI_NORMAL, DrawIconEx, GetCursorInfo, GetIconInfo, ICONINFO,
};
use windows::core::Error;

use crate::capture_visibility::AffinityGuard;
use crate::display::{DpiContext, Monitor, monitors, under_cursor};
use crate::win_error;

#[derive(Debug, Default)]
pub struct WindowsScreen;

impl Screen for WindowsScreen {
    fn displays(&self) -> Result<Vec<Display>, PlatformError> {
        let _dpi = DpiContext::physical()?;
        Ok(monitors()?
            .into_iter()
            .map(|monitor| monitor.display)
            .collect())
    }

    fn capture_with(&self, options: CaptureOptions) -> Result<Frame, PlatformError> {
        let _dpi = DpiContext::physical()?;
        let cursor_monitor = options.display.is_none().then(under_cursor).transpose()?;
        let monitor = monitors()?
            .into_iter()
            .find(|monitor| match options.display {
                Some(id) => monitor.display.id == id,
                None => cursor_monitor == Some(monitor.handle),
            })
            .ok_or_else(|| PlatformError::unsupported("capture", "display is not connected"))?;
        let _affinity = AffinityGuard::apply(options.own_windows);
        capture(&monitor, options.cursor)
    }

    fn pointer_display(&self) -> Result<Option<DisplayId>, PlatformError> {
        let _dpi = DpiContext::physical()?;
        let cursor_monitor = under_cursor()?;
        Ok(monitors()?
            .into_iter()
            .find(|monitor| monitor.handle == cursor_monitor)
            .map(|monitor| monitor.display.id))
    }

    fn pointer_position(&self) -> Result<Option<(f64, f64)>, PlatformError> {
        use windows::Win32::Foundation::POINT;
        use windows::Win32::UI::WindowsAndMessaging::GetCursorPos;
        let _dpi = DpiContext::physical()?;
        let mut pt = POINT::default();
        // SAFETY: [Buffer layout] GetCursorPos writes into an initialized POINT.
        unsafe { GetCursorPos(&raw mut pt) }
            .map_err(|error| win_error("read cursor position", error))?;
        Ok(Some((f64::from(pt.x), f64::from(pt.y))))
    }
}

fn capture(monitor: &Monitor, cursor: bool) -> Result<Frame, PlatformError> {
    let rect = monitor.rect;
    let w = rect.right.saturating_sub(rect.left);
    let h = rect.bottom.saturating_sub(rect.top);
    let size_error = |error| PlatformError::failed("capture dimensions", error);
    let width = u32::try_from(w).map_err(size_error)?;
    let height = u32::try_from(h).map_err(size_error)?;
    let bytes = u64::from(width) * u64::from(height) * 4;
    let bytes = usize::try_from(bytes)
        .map_err(|error| PlatformError::failed("capture buffer size", error))?;
    let mut rgba = Vec::new();
    rgba.try_reserve_exact(bytes)
        .map_err(|error| PlatformError::failed("allocate capture buffer", error))?;
    rgba.resize(bytes, 0);

    let desktop = DesktopDc::open()?;
    let memory = MemoryDc::new(&desktop)?;
    let bitmap = Bitmap::new(&desktop, w, h)?;
    {
        let _selected = Selection::new(&memory, &bitmap)?;
        // SAFETY: [Handle lifetime] Both DCs live through the blit; the destination bitmap is selected.
        unsafe {
            BitBlt(
                memory.0,
                0,
                0,
                w,
                h,
                Some(desktop.0),
                rect.left,
                rect.top,
                ROP_CODE(SRCCOPY.0 | CAPTUREBLT.0),
            )
        }
        .map_err(|error| win_error("copy desktop pixels", error))?;
        if cursor {
            draw_cursor(&memory, rect)?;
        }
    }

    let mut info = BITMAPINFO::default();
    info.bmiHeader.biSize = u32::try_from(size_of_val(&info.bmiHeader))
        .map_err(|error| PlatformError::failed("bitmap header size", error))?;
    info.bmiHeader.biWidth = w;
    info.bmiHeader.biHeight = -h;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB.0;
    // SAFETY: [Bounds/aliasing] Bitmap is deselected and rgba uniquely owns width×height×4 bytes;
    // a 32-bpp BI_RGB row needs no extra padding and has no palette.
    let rows = unsafe {
        GetDIBits(
            memory.0,
            bitmap.0,
            0,
            height,
            Some(rgba.as_mut_ptr().cast()),
            &raw mut info,
            DIB_RGB_COLORS,
        )
    };
    if rows != h || rows == 0 {
        return Err(PlatformError::failed(
            "read bitmap",
            format!("copied {rows} of {h} rows"),
        ));
    }
    for pixel in rgba.chunks_exact_mut(4) {
        if let [blue, _, red, alpha] = pixel {
            std::mem::swap(blue, red);
            *alpha = 255;
        }
    }
    Ok(Frame {
        display: monitor.display.id,
        bounds: monitor.display.bounds,
        width,
        height,
        rgba,
    })
}

struct DesktopDc(HDC);
impl DesktopDc {
    fn open() -> Result<Self, PlatformError> {
        // SAFETY: [FFI contract] A null window requests the screen DC.
        let dc = unsafe { GetDC(None) };
        if dc.is_invalid() {
            return Err(win_error("open desktop DC", Error::from_thread()));
        }
        Ok(Self(dc))
    }
}
impl Drop for DesktopDc {
    fn drop(&mut self) {
        // SAFETY: [Ownership] Same thread and null window as GetDC; this guard owns that acquisition.
        let _released = unsafe { ReleaseDC(None, self.0) };
    }
}

struct MemoryDc(HDC);
impl MemoryDc {
    fn new(desktop: &DesktopDc) -> Result<Self, PlatformError> {
        // SAFETY: [Handle lifetime] Desktop DC stays valid through CreateCompatibleDC.
        let dc = unsafe { CreateCompatibleDC(Some(desktop.0)) };
        if dc.is_invalid() {
            return Err(win_error("create capture DC", Error::from_thread()));
        }
        Ok(Self(dc))
    }
}
impl Drop for MemoryDc {
    fn drop(&mut self) {
        // SAFETY: [Ownership] This guard owns one compatible DC.
        let _deleted = unsafe { DeleteDC(self.0) };
    }
}

struct Bitmap(HBITMAP);
impl Bitmap {
    fn new(desktop: &DesktopDc, width: i32, height: i32) -> Result<Self, PlatformError> {
        // SAFETY: [Handle lifetime] Desktop DC is live, and the OS validates the integer dimensions.
        let bitmap = unsafe { CreateCompatibleBitmap(desktop.0, width, height) };
        if bitmap.is_invalid() {
            return Err(win_error("create capture bitmap", Error::from_thread()));
        }
        Ok(Self(bitmap))
    }
}
impl Drop for Bitmap {
    fn drop(&mut self) {
        if !self.0.is_invalid() {
            // SAFETY: [Ownership] This guard owns the bitmap; any selection borrows the guard.
            let _deleted = unsafe { DeleteObject(self.0.into()) };
        }
    }
}

struct Selection<'a> {
    dc: &'a MemoryDc,
    _bitmap: &'a Bitmap,
    previous: HGDIOBJ,
}
impl<'a> Selection<'a> {
    fn new(dc: &'a MemoryDc, bitmap: &'a Bitmap) -> Result<Self, PlatformError> {
        // SAFETY: [Handle lifetime] DC and its compatible bitmap are owned by the caller.
        let previous = unsafe { SelectObject(dc.0, bitmap.0.into()) };
        if previous.is_invalid() {
            return Err(win_error("select capture bitmap", Error::from_thread()));
        }
        Ok(Self {
            dc,
            _bitmap: bitmap,
            previous,
        })
    }
}
impl Drop for Selection<'_> {
    fn drop(&mut self) {
        // SAFETY: [Handle lifetime] The DC still owns the original stock bitmap.
        let _previous = unsafe { SelectObject(self.dc.0, self.previous) };
    }
}

fn draw_cursor(dc: &MemoryDc, rect: RECT) -> Result<(), PlatformError> {
    let mut cursor = CURSORINFO {
        cbSize: u32::try_from(size_of::<CURSORINFO>())
            .map_err(|error| PlatformError::failed("cursor info size", error))?,
        ..Default::default()
    };
    // SAFETY: [Buffer layout] The initialized CURSORINFO has the size declared in cbSize.
    unsafe { GetCursorInfo(&raw mut cursor) }.map_err(|error| win_error("read cursor", error))?;
    if cursor.flags.0 & CURSOR_SHOWING.0 == 0 {
        return Ok(());
    }
    let mut icon = ICONINFO::default();
    let handle = windows::Win32::UI::WindowsAndMessaging::HICON(cursor.hCursor.0);
    // SAFETY: [Buffer layout] The borrowed cursor handle is not freed; icon is a full output buffer.
    unsafe { GetIconInfo(handle, &raw mut icon) }
        .map_err(|error| win_error("read cursor hotspot", error))?;
    let _mask = Bitmap(icon.hbmMask);
    let _color = Bitmap(icon.hbmColor);
    let x = cursor
        .ptScreenPos
        .x
        .saturating_sub(rect.left)
        .saturating_sub(i32::try_from(icon.xHotspot).unwrap_or(i32::MAX));
    let y = cursor
        .ptScreenPos
        .y
        .saturating_sub(rect.top)
        .saturating_sub(i32::try_from(icon.yHotspot).unwrap_or(i32::MAX));
    // SAFETY: [FFI contract] DrawIconEx clips to the live DC and does not take cursor ownership.
    unsafe { DrawIconEx(dc.0, x, y, handle, 0, 0, 0, None, DI_NORMAL) }
        .map_err(|error| win_error("draw cursor", error))
}
