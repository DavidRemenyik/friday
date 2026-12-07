use crate::win::SetupError;
use tiny_skia::Pixmap;
use windows::Win32::Foundation::{COLORREF, HWND, POINT, SIZE};
use windows::Win32::Graphics::Gdi::{
    AC_SRC_ALPHA, AC_SRC_OVER, BI_RGB, BITMAPINFO, BITMAPINFOHEADER, BLENDFUNCTION,
    CreateCompatibleDC, CreateDIBSection, DIB_RGB_COLORS, DeleteDC, DeleteObject, GetDC, HBITMAP,
    HDC, HGDIOBJ, ReleaseDC, SelectObject,
};
use windows::Win32::UI::WindowsAndMessaging::{
    SPI_GETCLIENTAREAANIMATION, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, SystemParametersInfoW,
    ULW_ALPHA, UpdateLayeredWindow,
};

pub fn is_reduced_motion() -> bool {
    let mut animations_enabled: i32 = 1;
    // SAFETY: `animations_enabled` is a valid stack `BOOL`/`i32` for `SPI_GETCLIENTAREAANIMATION`.
    let ok = unsafe {
        SystemParametersInfoW(
            SPI_GETCLIENTAREAANIMATION,
            0,
            Some((&raw mut animations_enabled).cast()),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        )
    };
    ok.is_ok() && animations_enabled == 0
}

pub fn present_pixmap(hwnd: HWND, pixmap: &Pixmap) -> Result<(), SetupError> {
    let width = i32::try_from(pixmap.width())
        .map_err(|_| SetupError::Window(String::from("pixmap width overflow")))?;
    let height = i32::try_from(pixmap.height())
        .map_err(|_| SetupError::Window(String::from("pixmap height overflow")))?;

    // SAFETY: `GetDC(None)` acquires the screen DC, released before returning.
    let screen_dc = unsafe { GetDC(None) };
    if screen_dc.is_invalid() {
        return Err(SetupError::Window(String::from("GetDC failed")));
    }

    // SAFETY: `screen_dc` is a valid screen DC.
    let mem_dc = unsafe { CreateCompatibleDC(Some(screen_dc)) };
    if mem_dc.is_invalid() {
        // SAFETY: `screen_dc` was acquired via `GetDC(None)`.
        let _ = unsafe { ReleaseDC(None, screen_dc) };
        return Err(SetupError::Window(String::from(
            "CreateCompatibleDC failed",
        )));
    }

    let bmi = BITMAPINFO {
        bmiHeader: BITMAPINFOHEADER {
            biSize: u32::try_from(std::mem::size_of::<BITMAPINFOHEADER>()).unwrap_or(40),
            biWidth: width,
            biHeight: -height,
            biPlanes: 1,
            biBitCount: 32,
            biCompression: BI_RGB.0,
            ..BITMAPINFOHEADER::default()
        },
        ..BITMAPINFO::default()
    };

    let mut bits: *mut std::ffi::c_void = std::ptr::null_mut();
    // SAFETY: `mem_dc` and `bmi` are valid; `CreateDIBSection` allocates a top-down 32-bit BGRA buffer.
    let bitmap = unsafe {
        CreateDIBSection(
            Some(mem_dc),
            &raw const bmi,
            DIB_RGB_COLORS,
            &raw mut bits,
            None,
            0,
        )
    };
    let Ok(bitmap) = bitmap else {
        cleanup_dc(screen_dc, mem_dc, HBITMAP::default(), HGDIOBJ::default());
        return Err(SetupError::Window(String::from("CreateDIBSection failed")));
    };

    if bits.is_null() {
        cleanup_dc(screen_dc, mem_dc, bitmap, HGDIOBJ::default());
        return Err(SetupError::Window(String::from("DIB bits pointer is null")));
    }

    let pixel_count = usize::try_from(width).unwrap_or(0) * usize::try_from(height).unwrap_or(0);
    let byte_len = pixel_count * 4;
    let src = pixmap.data();
    // SAFETY: `CreateDIBSection` allocated `width * height * 4` writable bytes at `bits`.
    let dst = unsafe { std::slice::from_raw_parts_mut(bits.cast::<u8>(), byte_len) };
    for (src_px, dst_px) in src.chunks_exact(4).zip(dst.chunks_exact_mut(4)) {
        if let ([sr, sg, sb, sa], [db, dg, dr, da]) = (src_px, dst_px) {
            *db = *sb;
            *dg = *sg;
            *dr = *sr;
            *da = *sa;
        }
    }

    // SAFETY: `mem_dc` and `bitmap` are valid GDI objects.
    let prev = unsafe { SelectObject(mem_dc, HGDIOBJ(bitmap.0)) };

    let size = SIZE {
        cx: width,
        cy: height,
    };
    let src_pt = POINT { x: 0, y: 0 };
    let blend = BLENDFUNCTION {
        BlendOp: u8::try_from(AC_SRC_OVER).unwrap_or(0),
        BlendFlags: 0,
        SourceConstantAlpha: 255,
        AlphaFormat: u8::try_from(AC_SRC_ALPHA).unwrap_or(1),
    };

    // SAFETY: `hwnd`, `screen_dc`, and `mem_dc` are valid; `size`, `src_pt`, and `blend` live for the call.
    let update_res = unsafe {
        UpdateLayeredWindow(
            hwnd,
            Some(screen_dc),
            None,
            Some(&raw const size),
            Some(mem_dc),
            Some(&raw const src_pt),
            COLORREF(0),
            Some(&raw const blend),
            ULW_ALPHA,
        )
    };

    cleanup_dc(screen_dc, mem_dc, bitmap, prev);
    update_res.map_err(|err| SetupError::Window(format!("UpdateLayeredWindow: {err}")))
}

fn cleanup_dc(screen_dc: HDC, mem_dc: HDC, bitmap: HBITMAP, prev: HGDIOBJ) {
    if !prev.is_invalid() {
        // SAFETY: `prev` was returned by `SelectObject` on `mem_dc`.
        let _ = unsafe { SelectObject(mem_dc, prev) };
    }
    if !bitmap.is_invalid() {
        // SAFETY: `bitmap` is owned and no longer selected in `mem_dc`.
        if !unsafe { DeleteObject(HGDIOBJ(bitmap.0)) }.as_bool() {
            eprintln!("DeleteObject failed");
        }
    }
    if !mem_dc.is_invalid() {
        // SAFETY: `mem_dc` was created by `CreateCompatibleDC`.
        if !unsafe { DeleteDC(mem_dc) }.as_bool() {
            eprintln!("DeleteDC failed");
        }
    }
    if !screen_dc.is_invalid() {
        // SAFETY: `screen_dc` was acquired by `GetDC(None)`.
        let _ = unsafe { ReleaseDC(None, screen_dc) };
    }
}
