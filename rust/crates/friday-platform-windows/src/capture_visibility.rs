use std::collections::BTreeSet;
use std::ffi::c_void;
use std::sync::{LazyLock, Mutex, PoisonError};
use std::time::Duration;

use friday_platform::OwnWindows;
use windows::Win32::Foundation::{COLORREF, HWND, LPARAM};
use windows::Win32::Graphics::Dwm::DwmFlush;
use windows::Win32::System::Threading::GetCurrentProcessId;
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GWL_EXSTYLE, GetWindowDisplayAffinity, GetWindowLongW, GetWindowThreadProcessId,
    IsWindowVisible, LWA_ALPHA, SW_HIDE, SW_SHOWNA, SetLayeredWindowAttributes,
    SetWindowDisplayAffinity, ShowWindowAsync, WDA_EXCLUDEFROMCAPTURE, WDA_NONE,
    WINDOW_DISPLAY_AFFINITY, WS_EX_LAYERED, WS_EX_NOREDIRECTIONBITMAP,
};
use windows::core::BOOL;

static VISIBLE_HWNDS: LazyLock<Mutex<BTreeSet<isize>>> =
    LazyLock::new(|| Mutex::new(BTreeSet::new()));

pub fn register_visible_window(hwnd: isize) {
    VISIBLE_HWNDS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .insert(hwnd);
}

pub fn unregister_visible_window(hwnd: isize) {
    VISIBLE_HWNDS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .remove(&hwnd);
}

pub fn is_visible_window(hwnd: isize) -> bool {
    VISIBLE_HWNDS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .contains(&hwnd)
}

pub fn set_window_capture_excluded(hwnd: isize, excluded: bool) -> bool {
    let target = if excluded {
        WDA_EXCLUDEFROMCAPTURE
    } else {
        WDA_NONE
    };
    try_set_affinity(HWND(hwnd as *mut c_void), target)
}

fn try_set_affinity(hwnd: HWND, target: WINDOW_DISPLAY_AFFINITY) -> bool {
    // SAFETY: [FFI contract] hwnd belongs to the current process; target is a valid WDA flag.
    if unsafe { SetWindowDisplayAffinity(hwnd, target) }.is_ok() {
        return true;
    }
    // SAFETY: [FFI contract] GetWindowLongW reads extended style bits on an own HWND.
    let ex = u32::from_ne_bytes(unsafe { GetWindowLongW(hwnd, GWL_EXSTYLE) }.to_ne_bytes());
    if ex & WS_EX_LAYERED.0 != 0 && ex & WS_EX_NOREDIRECTIONBITMAP.0 == 0 {
        // SAFETY: [FFI contract] Layered windows without LWA_ALPHA fail WDA with ERROR_NOT_ENOUGH_MEMORY.
        let _lwa = unsafe { SetLayeredWindowAttributes(hwnd, COLORREF(0), 255, LWA_ALPHA) };
        // SAFETY: [FFI contract] Retry SetWindowDisplayAffinity on own HWND after LWA_ALPHA.
        if unsafe { SetWindowDisplayAffinity(hwnd, target) }.is_ok() {
            return true;
        }
    }
    false
}

pub(crate) struct AffinityGuard {
    restored_wda: Vec<(isize, u32)>,
    hidden_hwnds: Vec<isize>,
}

impl AffinityGuard {
    pub(crate) fn apply(mode: OwnWindows) -> Self {
        let own_windows = enumerate_own_visible_windows();
        let mut restored_wda = Vec::new();
        let mut hidden_hwnds = Vec::new();
        for raw_hwnd in own_windows {
            let hwnd = HWND(raw_hwnd as *mut c_void);
            let mut current = 0u32;
            // SAFETY: [Buffer layout] current is an initialized u32 out-parameter for an own HWND.
            let _got = unsafe { GetWindowDisplayAffinity(hwnd, &raw mut current) };
            let target = match mode {
                OwnWindows::Exclude => {
                    if is_visible_window(raw_hwnd) {
                        WDA_NONE
                    } else {
                        WDA_EXCLUDEFROMCAPTURE
                    }
                }
                OwnWindows::Include => WDA_NONE,
            };
            if current != target.0 {
                if try_set_affinity(hwnd, target) {
                    restored_wda.push((raw_hwnd, current));
                } else if target == WDA_EXCLUDEFROMCAPTURE {
                    // SAFETY: [FFI contract] Fallback for per-pixel transparent windows where WDA fails.
                    let _hid = unsafe { ShowWindowAsync(hwnd, SW_HIDE) };
                    hidden_hwnds.push(raw_hwnd);
                }
            }
        }
        if !restored_wda.is_empty() || !hidden_hwnds.is_empty() {
            // SAFETY: [FFI contract] DwmFlush waits for DWM composition before BitBlt.
            let _flushed = unsafe { DwmFlush() };
            std::thread::sleep(Duration::from_millis(120));
            // SAFETY: [FFI contract] Second flush ensures RDP/DWM commits the frame.
            let _flushed2 = unsafe { DwmFlush() };
        }
        Self {
            restored_wda,
            hidden_hwnds,
        }
    }
}

impl Drop for AffinityGuard {
    fn drop(&mut self) {
        let mut changed = false;
        for &(raw_hwnd, previous) in &self.restored_wda {
            let hwnd = HWND(raw_hwnd as *mut c_void);
            if try_set_affinity(hwnd, WINDOW_DISPLAY_AFFINITY(previous)) {
                changed = true;
            }
        }
        for &raw_hwnd in &self.hidden_hwnds {
            let hwnd = HWND(raw_hwnd as *mut c_void);
            // SAFETY: [FFI contract] Restores visibility without stealing focus on an own HWND.
            let _shown = unsafe { ShowWindowAsync(hwnd, SW_SHOWNA) };
            changed = true;
        }
        if changed {
            // SAFETY: [FFI contract] DwmFlush synchronizes the restored state with DWM.
            let _flushed = unsafe { DwmFlush() };
        }
    }
}

struct EnumContext {
    pid: u32,
    hwnds: Vec<isize>,
}

fn enumerate_own_visible_windows() -> Vec<isize> {
    // SAFETY: [FFI contract] GetCurrentProcessId has no preconditions.
    let pid = unsafe { GetCurrentProcessId() };
    let mut ctx = EnumContext {
        pid,
        hwnds: Vec::new(),
    };
    let ptr = std::ptr::from_mut(&mut ctx).expose_provenance();
    // SAFETY: [Pointer lifetime] EnumWindows invokes collect_own synchronously while ctx is live.
    let _ok = unsafe {
        EnumWindows(
            Some(collect_own),
            LPARAM(isize::from_ne_bytes(ptr.to_ne_bytes())),
        )
    };
    ctx.hwnds
}

unsafe extern "system" fn collect_own(hwnd: HWND, lparam: LPARAM) -> BOOL {
    let ctx_ptr = std::ptr::with_exposed_provenance_mut::<EnumContext>(usize::from_ne_bytes(
        lparam.0.to_ne_bytes(),
    ));
    // SAFETY: [FFI contract] IsWindowVisible accepts any enumerated top-level HWND.
    if !unsafe { IsWindowVisible(hwnd) }.as_bool() {
        return BOOL(1);
    }
    let mut win_pid = 0u32;
    // SAFETY: [Buffer layout] win_pid is a valid initialized u32 out-parameter.
    let _tid = unsafe { GetWindowThreadProcessId(hwnd, Some(&raw mut win_pid)) };
    // SAFETY: [Pointer lifetime/aliasing] EnumWindows calls this callback serially while ctx is live.
    let ctx = unsafe { &mut *ctx_ptr };
    if win_pid == ctx.pid {
        ctx.hwnds.push(hwnd.0 as isize);
    }
    BOOL(1)
}
