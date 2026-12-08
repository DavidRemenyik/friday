use std::collections::BTreeMap;
use std::ffi::OsStr;
use std::fs;
use std::mem::size_of;
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use friday_platform::{BrowserTab, DesktopEnv, InstalledApp, PlatformError, Rect, WindowInfo};
use windows::Win32::Foundation::{CloseHandle, HWND, LPARAM, RECT};
use windows::Win32::Graphics::Dwm::{DWMWA_CLOAKED, DwmGetWindowAttribute};
use windows::Win32::System::Threading::{
    OpenProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION, QueryFullProcessImageNameW,
};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GWL_EXSTYLE, GetForegroundWindow, GetWindowLongW, GetWindowRect,
    GetWindowTextLengthW, GetWindowTextW, GetWindowThreadProcessId, IsIconic, IsWindowVisible,
    SW_SHOWNORMAL, WS_EX_TOOLWINDOW,
};
use windows::core::{BOOL, PCWSTR, PWSTR, w};

use crate::display::DpiContext;
use crate::tabs;

#[derive(Debug, Default)]
pub struct WindowsDesktop;

impl DesktopEnv for WindowsDesktop {
    fn windows(&self) -> Result<Vec<WindowInfo>, PlatformError> {
        let _dpi = DpiContext::physical()?;
        // SAFETY: [FFI contract] GetForegroundWindow has no preconditions.
        let foreground = unsafe { GetForegroundWindow() };
        let mut out = Vec::new();
        let mut ctx = WindowEnumCtx {
            foreground,
            out: &mut out,
        };
        let ptr = std::ptr::from_mut(&mut ctx).expose_provenance();
        // SAFETY: [Pointer lifetime] EnumWindows invokes collect_window synchronously while ctx is live.
        let _ok = unsafe {
            EnumWindows(
                Some(collect_window),
                LPARAM(isize::from_ne_bytes(ptr.to_ne_bytes())),
            )
        };
        Ok(out)
    }

    fn focused_app(&self) -> Result<Option<String>, PlatformError> {
        // SAFETY: [FFI contract] GetForegroundWindow has no preconditions.
        let hwnd = unsafe { GetForegroundWindow() };
        if hwnd.0.is_null() {
            return Ok(None);
        }
        let mut pid = 0u32;
        // SAFETY: [Buffer layout] pid is an initialized u32 out-parameter.
        let _tid = unsafe { GetWindowThreadProcessId(hwnd, Some(&raw mut pid)) };
        Ok(process_name(pid))
    }

    fn installed_apps(&self) -> Result<Vec<InstalledApp>, PlatformError> {
        let mut found: BTreeMap<String, InstalledApp> = BTreeMap::new();
        for root in start_menu_roots() {
            collect_shortcuts(&root, &mut found);
        }
        for (name, exe) in [
            ("Notepad", "notepad.exe"),
            ("Calculator", "calc.exe"),
            ("Paint", "mspaint.exe"),
            ("Command Prompt", "cmd.exe"),
            ("PowerShell", "powershell.exe"),
        ] {
            found
                .entry(name.to_ascii_lowercase())
                .or_insert_with(|| InstalledApp {
                    name: name.to_owned(),
                    launch_id: exe.to_owned(),
                });
        }
        Ok(found.into_values().collect())
    }

    fn launch_app(&self, app: &InstalledApp) -> Result<(), PlatformError> {
        shell_open(&app.launch_id, "launch app")
    }

    fn open_url(&self, url: &str) -> Result<(), PlatformError> {
        let trimmed = url.trim();
        if !trimmed.starts_with("http://") && !trimmed.starts_with("https://") {
            return Err(PlatformError::failed(
                "open url",
                "URL must start with http:// or https://",
            ));
        }
        shell_open(trimmed, "open url")
    }

    fn list_tabs(&self) -> Result<Vec<BrowserTab>, PlatformError> {
        tabs::list_browser_tabs()
    }

    fn switch_tab(&self, id: &str) -> Result<(), PlatformError> {
        tabs::switch_tab(id)
    }
}

fn shell_open(target: &str, what: &'static str) -> Result<(), PlatformError> {
    let wide: Vec<u16> = OsStr::new(target).encode_wide().chain([0]).collect();
    // SAFETY: [Buffer layout] wide is NUL-terminated UTF-16 valid for the ShellExecuteW call.
    let instance = unsafe {
        ShellExecuteW(
            None,
            w!("open"),
            PCWSTR(wide.as_ptr()),
            PCWSTR::null(),
            PCWSTR::null(),
            SW_SHOWNORMAL,
        )
    };
    if (instance.0 as isize) <= 32 {
        return Err(PlatformError::failed(
            what,
            format!("ShellExecuteW failed with code {}", instance.0 as isize),
        ));
    }
    Ok(())
}

struct WindowEnumCtx<'a> {
    foreground: HWND,
    out: &'a mut Vec<WindowInfo>,
}

unsafe extern "system" fn collect_window(hwnd: HWND, lparam: LPARAM) -> BOOL {
    let ctx_ptr = std::ptr::with_exposed_provenance_mut::<WindowEnumCtx<'_>>(usize::from_ne_bytes(
        lparam.0.to_ne_bytes(),
    ));
    // SAFETY: [FFI contract] IsWindowVisible accepts any enumerated top-level HWND.
    if !unsafe { IsWindowVisible(hwnd) }.as_bool() {
        return BOOL(1);
    }
    // SAFETY: [FFI contract] GetWindowLongW reads style bits on an enumerated HWND.
    let ex_style = u32::from_ne_bytes(unsafe { GetWindowLongW(hwnd, GWL_EXSTYLE) }.to_ne_bytes());
    if ex_style & WS_EX_TOOLWINDOW.0 != 0 {
        return BOOL(1);
    }
    let mut cloaked = 0u32;
    // SAFETY: [Buffer layout] cloaked is a 4-byte u32 matching DWMWA_CLOAKED.
    let _cloaked = unsafe {
        DwmGetWindowAttribute(
            hwnd,
            DWMWA_CLOAKED,
            std::ptr::from_mut(&mut cloaked).cast(),
            u32::try_from(size_of::<u32>()).unwrap_or(4),
        )
    };
    if cloaked != 0 {
        return BOOL(1);
    }
    let title = window_title(hwnd);
    if title.is_empty() {
        return BOOL(1);
    }
    let mut pid = 0u32;
    // SAFETY: [Buffer layout] pid is an initialized u32 out-parameter.
    let _tid = unsafe { GetWindowThreadProcessId(hwnd, Some(&raw mut pid)) };
    let app = process_name(pid).unwrap_or_else(|| format!("pid:{pid}"));
    // SAFETY: [FFI contract] IsIconic checks minimized state on an enumerated HWND.
    let minimized = unsafe { IsIconic(hwnd) }.as_bool();
    let mut rect = RECT::default();
    // SAFETY: [Buffer layout] rect is an initialized RECT out-parameter.
    let bounds = if unsafe { GetWindowRect(hwnd, &raw mut rect) }.is_ok()
        && rect.right > rect.left
        && rect.bottom > rect.top
    {
        Some(Rect {
            x: f64::from(rect.left),
            y: f64::from(rect.top),
            width: f64::from(rect.right - rect.left),
            height: f64::from(rect.bottom - rect.top),
        })
    } else {
        None
    };
    // SAFETY: [Pointer lifetime/aliasing] EnumWindows calls this serially while ctx is live.
    let ctx = unsafe { &mut *ctx_ptr };
    ctx.out.push(WindowInfo {
        id: format!("0x{:x}", hwnd.0 as usize),
        app,
        title,
        pid,
        bounds,
        focused: hwnd == ctx.foreground,
        minimized,
        hidden: false,
    });
    BOOL(1)
}

fn window_title(hwnd: HWND) -> String {
    // SAFETY: [FFI contract] GetWindowTextLengthW accepts an enumerated HWND.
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

pub(crate) fn process_name(pid: u32) -> Option<String> {
    if pid == 0 {
        return None;
    }
    // SAFETY: [FFI contract] OpenProcess requests limited query rights for pid.
    let handle = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) }.ok()?;
    let mut buf = [0u16; 512];
    let mut len = u32::try_from(buf.len()).unwrap_or(512);
    // SAFETY: [Buffer layout] buf has length len for QueryFullProcessImageNameW.
    let ok = unsafe {
        QueryFullProcessImageNameW(
            handle,
            PROCESS_NAME_WIN32,
            PWSTR(buf.as_mut_ptr()),
            &raw mut len,
        )
    };
    // SAFETY: [Ownership] handle was returned by OpenProcess above.
    let _closed = unsafe { CloseHandle(handle) };
    ok.ok()?;
    let count = usize::try_from(len).unwrap_or(0).min(buf.len());
    let path_str = String::from_utf16_lossy(buf.get(..count).unwrap_or_default());
    Path::new(&path_str)
        .file_stem()
        .and_then(|s| s.to_str())
        .map(str::to_owned)
}

fn start_menu_roots() -> Vec<PathBuf> {
    let mut roots = Vec::new();
    for var in ["ProgramData", "APPDATA"] {
        if let Some(base) = std::env::var_os(var).filter(|v| !v.is_empty()) {
            roots.push(PathBuf::from(base).join(r"Microsoft\Windows\Start Menu\Programs"));
        }
    }
    roots
}

fn collect_shortcuts(dir: &Path, out: &mut BTreeMap<String, InstalledApp>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            collect_shortcuts(&path, out);
        } else if path
            .extension()
            .and_then(|e| e.to_str())
            .is_some_and(|e| e.eq_ignore_ascii_case("lnk"))
            && let Some(stem) = path.file_stem().and_then(|s| s.to_str())
        {
            out.entry(stem.to_ascii_lowercase())
                .or_insert_with(|| InstalledApp {
                    name: stem.to_owned(),
                    launch_id: path.to_string_lossy().into_owned(),
                });
        }
    }
}
