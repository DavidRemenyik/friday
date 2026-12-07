use crate::cli::{CliOptions, ExitCode};
use crate::face::Point2D;
use crate::ui_state::{LOGICAL_HEIGHT, LOGICAL_WIDTH};
use crate::win::SetupError;
use crate::win::window_app::AppWindow;
use std::cell::RefCell;
use tiny_skia::Pixmap;
use windows::Win32::Foundation::{HINSTANCE, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::HiDpi::{
    DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, GetDpiForWindow, SetProcessDpiAwarenessContext,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DispatchMessageW, GetMessageW, GetSystemMetrics, IDC_ARROW,
    KillTimer, LoadCursorW, MSG, PostQuitMessage, RegisterClassW, SM_CXSCREEN, SM_CYSCREEN,
    SW_SHOW, SetTimer, ShowWindow, TranslateMessage, WM_DESTROY, WM_KEYDOWN, WM_LBUTTONDOWN,
    WM_MOUSEMOVE, WM_TIMER, WNDCLASSW, WS_EX_APPWINDOW, WS_EX_LAYERED, WS_POPUP,
};
use windows::core::{HSTRING, PCWSTR};

const TIMER_ID: usize = 1;
const FRAME_MS: u32 = 16;

thread_local! {
    static ACTIVE: RefCell<Option<AppWindow>> = const { RefCell::new(None) };
}

pub fn run_gui(opts: CliOptions) -> Result<ExitCode, SetupError> {
    // SAFETY: Setting process DPI awareness before window creation is safe and idempotent.
    let dpi_res =
        unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
    if let Err(err) = dpi_res {
        eprintln!("SetProcessDpiAwarenessContext: {err}");
    }

    // SAFETY: `GetModuleHandleW(None)` returns the current executable's `HMODULE`.
    let module = unsafe { GetModuleHandleW(None) }
        .map_err(|err| SetupError::Window(format!("GetModuleHandleW: {err}")))?;
    let class_name = HSTRING::from("FridaySetupWindowClass");
    let title = HSTRING::from("Friday Setup");

    // SAFETY: `LoadCursorW(None, IDC_ARROW)` loads the standard system arrow cursor.
    let cursor = unsafe { LoadCursorW(None, IDC_ARROW) }.unwrap_or_default();
    let wc = WNDCLASSW {
        lpfnWndProc: Some(wnd_proc),
        hInstance: HINSTANCE(module.0),
        lpszClassName: PCWSTR(class_name.as_ptr()),
        hCursor: cursor,
        ..WNDCLASSW::default()
    };
    // SAFETY: `wc` is fully initialized with a live class name and valid `wnd_proc`.
    let atom = unsafe { RegisterClassW(&raw const wc) };
    if atom == 0 {
        return Err(SetupError::Window(String::from("RegisterClassW failed")));
    }

    // SAFETY: `GetSystemMetrics` takes integer constants and requires no pointers.
    let screen_w = unsafe { GetSystemMetrics(SM_CXSCREEN) };
    // SAFETY: `GetSystemMetrics` takes integer constants and requires no pointers.
    let screen_h = unsafe { GetSystemMetrics(SM_CYSCREEN) };

    let init_w = round_i32(LOGICAL_WIDTH);
    let init_h = round_i32(LOGICAL_HEIGHT);
    let x = ((screen_w - init_w) / 2).max(0);
    let y = ((screen_h - init_h) / 2).max(0);

    // SAFETY: `class_name` and `title` are valid UTF-16 strings; `module` is current instance.
    let hwnd = unsafe {
        CreateWindowExW(
            WS_EX_LAYERED | WS_EX_APPWINDOW,
            PCWSTR(class_name.as_ptr()),
            PCWSTR(title.as_ptr()),
            WS_POPUP,
            x,
            y,
            init_w,
            init_h,
            None,
            None,
            Some(HINSTANCE(module.0)),
            None,
        )
    }
    .map_err(|err| SetupError::Window(format!("CreateWindowExW: {err}")))?;

    // SAFETY: `hwnd` was just created on this thread.
    let dpi = unsafe { GetDpiForWindow(hwnd) };
    let scale = if dpi > 0 {
        f32::from(u16::try_from(dpi).unwrap_or(96)) / 96.0
    } else {
        1.0
    };
    let phys_w = round_u32(LOGICAL_WIDTH * scale).max(1);
    let phys_h = round_u32(LOGICAL_HEIGHT * scale).max(1);
    let pixmap = Pixmap::new(phys_w, phys_h)
        .ok_or_else(|| SetupError::Window(String::from("allocate pixmap")))?;

    let mut app = AppWindow::new(hwnd, scale, pixmap, opts);
    app.paint_now();

    ACTIVE.with(|slot| {
        *slot.borrow_mut() = Some(app);
    });

    // SAFETY: `hwnd` is a valid top-level window on this thread.
    let _was_visible = unsafe { ShowWindow(hwnd, SW_SHOW) }.as_bool();
    // SAFETY: `hwnd` is valid; registers a 60fps animation timer.
    let _ = unsafe { SetTimer(Some(hwnd), TIMER_ID, FRAME_MS, None) };

    let mut msg = MSG::default();
    loop {
        // SAFETY: `msg` is a valid writable `MSG` struct on this thread.
        let status = unsafe { GetMessageW(&raw mut msg, None, 0, 0) };
        if status.0 <= 0 {
            break;
        }
        // SAFETY: `msg` was populated by `GetMessageW`.
        let _translated = unsafe { TranslateMessage(&raw const msg) }.as_bool();
        // SAFETY: `msg` was populated by `GetMessageW`.
        let _ = unsafe { DispatchMessageW(&raw const msg) };
    }

    let result = ACTIVE.with(|slot| {
        slot.borrow_mut()
            .take()
            .map_or(ExitCode::Cancelled, |a| a.exit_code)
    });
    Ok(result)
}

unsafe extern "system" fn wnd_proc(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match msg {
        WM_TIMER => {
            ACTIVE.with(|slot| {
                if let Some(app) = slot.borrow_mut().as_mut() {
                    app.tick();
                }
            });
            LRESULT(0)
        }
        WM_MOUSEMOVE => {
            let logical = decode_lparam(lparam);
            ACTIVE.with(|slot| {
                if let Some(app) = slot.borrow_mut().as_mut() {
                    let pt = Point2D::new(logical.x / app.scale, logical.y / app.scale);
                    app.ui.update_pointer(pt);
                }
            });
            LRESULT(0)
        }
        WM_LBUTTONDOWN => {
            let logical = decode_lparam(lparam);
            ACTIVE.with(|slot| {
                if let Some(app) = slot.borrow_mut().as_mut() {
                    let pt = Point2D::new(logical.x / app.scale, logical.y / app.scale);
                    app.on_left_click(pt);
                }
            });
            LRESULT(0)
        }
        WM_KEYDOWN => {
            let vk = u16::try_from(wparam.0 & 0xFFFF).unwrap_or(0);
            ACTIVE.with(|slot| {
                if let Some(app) = slot.borrow_mut().as_mut() {
                    app.on_key_down(vk);
                }
            });
            LRESULT(0)
        }
        WM_DESTROY => {
            // SAFETY: `hwnd` is the window being destroyed; killing our timer is safe.
            if let Err(err) = unsafe { KillTimer(Some(hwnd), TIMER_ID) } {
                eprintln!("KillTimer: {err}");
            }
            // SAFETY: `PostQuitMessage(0)` ends the message loop on this thread.
            unsafe { PostQuitMessage(0) };
            LRESULT(0)
        }
        _ => {
            // SAFETY: Forwarding unhandled messages to `DefWindowProcW` is standard Win32 practice.
            unsafe { DefWindowProcW(hwnd, msg, wparam, lparam) }
        }
    }
}

fn decode_lparam(lparam: LPARAM) -> Point2D {
    let raw = lparam.0;
    #[expect(
        clippy::cast_possible_truncation,
        reason = "Win32 LPARAM packs signed 16-bit x/y"
    )]
    let x = (raw & 0xFFFF) as i16;
    #[expect(
        clippy::cast_possible_truncation,
        reason = "Win32 LPARAM packs signed 16-bit x/y"
    )]
    let y = ((raw >> 16) & 0xFFFF) as i16;
    Point2D::new(f32::from(x), f32::from(y))
}

fn round_i32(v: f32) -> i32 {
    #[expect(
        clippy::cast_possible_truncation,
        reason = "window dimensions fit in i32"
    )]
    {
        v.round() as i32
    }
}

fn round_u32(v: f32) -> u32 {
    #[expect(
        clippy::cast_possible_truncation,
        clippy::cast_sign_loss,
        reason = "window dimensions are positive"
    )]
    {
        v.max(1.0).round() as u32
    }
}
