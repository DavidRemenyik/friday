use std::mem::size_of;

use friday_platform::{ActivitySource, ForegroundSnapshot, PlatformError, SessionActivity};
use windows::Win32::Foundation::HWND;
use windows::Win32::System::StationsAndDesktops::{
    CloseDesktop, DESKTOP_ACCESS_FLAGS, DESKTOP_CONTROL_FLAGS, OpenInputDesktop,
};
use windows::Win32::System::SystemInformation::GetTickCount;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetLastInputInfo, LASTINPUTINFO};
use windows::Win32::UI::WindowsAndMessaging::{
    GetForegroundWindow, GetWindowTextLengthW, GetWindowTextW, GetWindowThreadProcessId,
};

use crate::activity_uia;
use crate::desktop::process_name;

#[derive(Debug, Default)]
pub struct WindowsActivity;

impl ActivitySource for WindowsActivity {
    fn session(&self) -> SessionActivity {
        SessionActivity {
            unlocked: input_desktop_unlocked(),
            idle_seconds: last_input_idle_secs(),
            display_kept_awake: false,
        }
    }

    fn foreground(&self) -> Result<Option<ForegroundSnapshot>, PlatformError> {
        let Some((hwnd, pid, app_name, title)) = foreground_window_meta() else {
            return Ok(None);
        };
        let app_id = app_name.to_ascii_lowercase();
        let window_id = format!("0x{:x}", hwnd.0 as usize);
        let raw_hwnd = hwnd.0 as usize;
        let uia = activity_uia::extract_window(raw_hwnd, &app_id)?;
        let Some((after_hwnd, after_pid, _, after_title)) = foreground_window_meta() else {
            return Ok(None);
        };
        if after_hwnd != hwnd || after_pid != pid || after_title != title {
            return Ok(None);
        }
        Ok(Some(ForegroundSnapshot {
            app_id: app_name.to_ascii_lowercase(),
            app_name,
            pid,
            window_id,
            title,
            url: uia.url,
            content: uia.content,
            focus_role: uia.focus_role,
            focus_label: uia.focus_label,
            focus_secure: uia.focus_secure,
            is_private: uia.is_private,
        }))
    }
}

fn input_desktop_unlocked() -> bool {
    // SAFETY: [FFI contract] OpenInputDesktop takes plain flags and returns an optional HDESK.
    match unsafe {
        OpenInputDesktop(
            DESKTOP_CONTROL_FLAGS::default(),
            false,
            DESKTOP_ACCESS_FLAGS(0x0100),
        )
    } {
        Ok(desk) => {
            // SAFETY: [Ownership] desk was returned by OpenInputDesktop above.
            let _closed = unsafe { CloseDesktop(desk) };
            true
        }
        Err(_) => false,
    }
}

fn last_input_idle_secs() -> Option<f64> {
    let mut info = LASTINPUTINFO {
        cbSize: u32::try_from(size_of::<LASTINPUTINFO>()).unwrap_or(8),
        dwTime: 0,
    };
    // SAFETY: [Buffer layout] info has cbSize set to sizeof(LASTINPUTINFO) and is initialized.
    let ok = unsafe { GetLastInputInfo(&raw mut info) }.as_bool();
    if !ok {
        return None;
    }
    // SAFETY: [FFI contract] GetTickCount has no preconditions.
    let now = unsafe { GetTickCount() };
    let elapsed_ms = now.wrapping_sub(info.dwTime);
    Some(f64::from(elapsed_ms) / 1000.0)
}

fn foreground_window_meta() -> Option<(HWND, u32, String, String)> {
    // SAFETY: [FFI contract] GetForegroundWindow has no preconditions.
    let hwnd = unsafe { GetForegroundWindow() };
    if hwnd.0.is_null() {
        return None;
    }
    let mut pid = 0u32;
    // SAFETY: [Buffer layout] pid is an initialized u32 out-parameter.
    let _tid = unsafe { GetWindowThreadProcessId(hwnd, Some(&raw mut pid)) };
    if pid == 0 {
        return None;
    }
    let app = process_name(pid)?;
    let title = read_window_title(hwnd);
    Some((hwnd, pid, app, title))
}

fn read_window_title(hwnd: HWND) -> String {
    // SAFETY: [FFI contract] GetWindowTextLengthW accepts any valid foreground HWND.
    let len = unsafe { GetWindowTextLengthW(hwnd) };
    let Ok(cap) = usize::try_from(len) else {
        return String::new();
    };
    if cap == 0 {
        return String::new();
    }
    let mut buf = vec![0u16; cap + 1];
    // SAFETY: [Buffer layout] buf has room for cap + 1 UTF-16 code units.
    let written = unsafe { GetWindowTextW(hwnd, &mut buf) };
    let count = usize::try_from(written).unwrap_or(0).min(buf.len());
    String::from_utf16_lossy(buf.get(..count).unwrap_or_default())
}
