use std::collections::HashMap;
use std::ffi::c_void;
use std::sync::{LazyLock, Mutex, PoisonError};
use std::thread;

use friday_platform::{BrowserTab, PlatformError};
use windows::Win32::Foundation::HWND;
use windows::Win32::System::Com::{
    CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoUninitialize,
};
use windows::Win32::System::Variant::VARIANT;
use windows::Win32::UI::Accessibility as a;
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GetWindowThreadProcessId, IsWindowVisible, SetForegroundWindow,
};
use windows::core::{BOOL, Error, Interface};

use crate::desktop::process_name;
use crate::win_error;

#[derive(Clone)]
struct TabTarget {
    hwnd: isize,
    index: i32,
}

static TAB_CACHE: LazyLock<Mutex<HashMap<String, TabTarget>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

pub(crate) fn list_browser_tabs() -> Result<Vec<BrowserTab>, PlatformError> {
    let browsers = enumerate_browser_windows();
    if browsers.is_empty() {
        return Ok(Vec::new());
    }
    with_uia(move |automation| {
        let tab_cond = create_control_type_condition(automation, a::UIA_TabItemControlTypeId)?;
        let edit_cond = create_control_type_condition(automation, a::UIA_EditControlTypeId)?;
        let mut tabs = Vec::new();
        let mut cache = HashMap::new();

        for (raw_hwnd, browser) in browsers {
            let hwnd = HWND(raw_hwnd as *mut c_void);
            // SAFETY: [COM lifetime] automation is live in this COM apartment.
            let Ok(root) = (unsafe { automation.ElementFromHandle(hwnd) }) else {
                continue;
            };
            let active_url = find_address_bar_url(&root, &edit_cond);
            // SAFETY: [COM lifetime] root and tab_cond belong to this COM apartment.
            let Ok(array) = (unsafe { root.FindAll(a::TreeScope_Descendants, &tab_cond) }) else {
                continue;
            };
            // SAFETY: [COM lifetime] array is a live UIA element array.
            let count = unsafe { array.Length() }.unwrap_or(0).min(250);
            for idx in 0..count {
                // SAFETY: [Bounds] idx is strictly less than array.Length().
                let Ok(el) = (unsafe { array.GetElement(idx) }) else {
                    continue;
                };
                // SAFETY: [COM lifetime] el is a live UIA element in this apartment.
                let title = unsafe { el.CurrentName() }
                    .map(|s| s.to_string())
                    .unwrap_or_default();
                let active = is_tab_selected(&el);
                let id = format!("t{}", tabs.len() + 1);
                cache.insert(
                    id.clone(),
                    TabTarget {
                        hwnd: raw_hwnd,
                        index: idx,
                    },
                );
                tabs.push(BrowserTab {
                    id,
                    browser: browser.to_owned(),
                    title,
                    url: if active {
                        active_url.clone()
                    } else {
                        String::new()
                    },
                    active,
                });
            }
        }
        *TAB_CACHE.lock().unwrap_or_else(PoisonError::into_inner) = cache;
        Ok(tabs)
    })
}

pub(crate) fn switch_tab(id: &str) -> Result<(), PlatformError> {
    let target = TAB_CACHE
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .get(id)
        .cloned()
        .ok_or_else(|| {
            PlatformError::failed("switch tab", "Unknown tab id; call list_tabs again")
        })?;
    with_uia(move |automation| {
        let hwnd = HWND(target.hwnd as *mut c_void);
        let tab_cond = create_control_type_condition(automation, a::UIA_TabItemControlTypeId)?;
        // SAFETY: [COM lifetime] automation is live in this COM apartment.
        let root = unsafe { automation.ElementFromHandle(hwnd) }.map_err(uia_error)?;
        // SAFETY: [COM lifetime] root and tab_cond belong to this COM apartment.
        let array =
            unsafe { root.FindAll(a::TreeScope_Descendants, &tab_cond) }.map_err(uia_error)?;
        // SAFETY: [COM lifetime] array is live in this apartment.
        let len = unsafe { array.Length() }.map_err(uia_error)?;
        if target.index < 0 || target.index >= len {
            return Err(PlatformError::failed(
                "switch tab",
                "Tab no longer exists; call list_tabs again",
            ));
        }
        // SAFETY: [Bounds] target.index was checked to be in 0..len.
        let el = unsafe { array.GetElement(target.index) }.map_err(uia_error)?;
        let selected = select_or_invoke(&el);
        // SAFETY: [FFI contract] SetForegroundWindow brings the browser window forward.
        let _fg = unsafe { SetForegroundWindow(hwnd) };
        if selected {
            Ok(())
        } else {
            Err(PlatformError::failed(
                "switch tab",
                "Could not activate that browser tab",
            ))
        }
    })
}

fn create_control_type_condition(
    automation: &a::IUIAutomation,
    control_type: a::UIA_CONTROLTYPE_ID,
) -> Result<a::IUIAutomationCondition, PlatformError> {
    let val = VARIANT::from(control_type.0);
    // SAFETY: [COM lifetime] automation and val are live for the duration of the call.
    unsafe { automation.CreatePropertyCondition(a::UIA_ControlTypePropertyId, &val) }
        .map_err(uia_error)
}

fn is_tab_selected(el: &a::IUIAutomationElement) -> bool {
    // SAFETY: [COM lifetime] el is a live UIA element.
    let Ok(raw) = (unsafe { el.GetCurrentPattern(a::UIA_SelectionItemPatternId) }) else {
        return false;
    };
    let Ok(pat) = raw.cast::<a::IUIAutomationSelectionItemPattern>() else {
        return false;
    };
    // SAFETY: [COM lifetime] pat is a live SelectionItem pattern proxy.
    unsafe { pat.CurrentIsSelected() }.is_ok_and(BOOL::as_bool)
}

fn select_or_invoke(el: &a::IUIAutomationElement) -> bool {
    // SAFETY: [COM lifetime] el is a live UIA element.
    if let Ok(raw) = unsafe { el.GetCurrentPattern(a::UIA_SelectionItemPatternId) }
        && let Ok(pat) = raw.cast::<a::IUIAutomationSelectionItemPattern>()
    {
        // SAFETY: [COM lifetime] pat is live in this apartment.
        if unsafe { pat.Select() }.is_ok() {
            return true;
        }
    }
    // SAFETY: [COM lifetime] el is a live UIA element.
    if let Ok(raw) = unsafe { el.GetCurrentPattern(a::UIA_InvokePatternId) }
        && let Ok(pat) = raw.cast::<a::IUIAutomationInvokePattern>()
    {
        // SAFETY: [COM lifetime] pat is live in this apartment.
        if unsafe { pat.Invoke() }.is_ok() {
            return true;
        }
    }
    false
}

fn find_address_bar_url(
    root: &a::IUIAutomationElement,
    edit_cond: &a::IUIAutomationCondition,
) -> String {
    // SAFETY: [COM lifetime] root and edit_cond belong to this apartment.
    let Ok(edits) = (unsafe { root.FindAll(a::TreeScope_Descendants, edit_cond) }) else {
        return String::new();
    };
    // SAFETY: [COM lifetime] edits is a live UIA array.
    let count = unsafe { edits.Length() }.unwrap_or(0).min(12);
    for idx in 0..count {
        // SAFETY: [Bounds] idx < count <= edits.Length().
        let Ok(el) = (unsafe { edits.GetElement(idx) }) else {
            continue;
        };
        // SAFETY: [COM lifetime] el is a live UIA element.
        if let Ok(raw) = unsafe { el.GetCurrentPattern(a::UIA_ValuePatternId) }
            && let Ok(pat) = raw.cast::<a::IUIAutomationValuePattern>()
        {
            // SAFETY: [COM lifetime] pat is a live ValuePattern proxy in this apartment.
            if let Ok(val) = unsafe { pat.CurrentValue() } {
                let text = val.to_string();
                let trimmed = text.trim();
                if trimmed.starts_with("http://")
                    || trimmed.starts_with("https://")
                    || (trimmed.contains('.') && !trimmed.contains(' '))
                {
                    return trimmed.to_owned();
                }
            }
        }
    }
    String::new()
}

fn enumerate_browser_windows() -> Vec<(isize, &'static str)> {
    use windows::Win32::Foundation::LPARAM;
    let mut found = Vec::new();
    let ptr = std::ptr::from_mut(&mut found).expose_provenance();
    // SAFETY: [Pointer lifetime] EnumWindows invokes collect_browser synchronously while found is live.
    let _ok = unsafe {
        EnumWindows(
            Some(collect_browser),
            LPARAM(isize::from_ne_bytes(ptr.to_ne_bytes())),
        )
    };
    found
}

unsafe extern "system" fn collect_browser(
    hwnd: HWND,
    lparam: windows::Win32::Foundation::LPARAM,
) -> BOOL {
    let ptr = std::ptr::with_exposed_provenance_mut::<Vec<(isize, &'static str)>>(
        usize::from_ne_bytes(lparam.0.to_ne_bytes()),
    );
    // SAFETY: [FFI contract] IsWindowVisible accepts an enumerated top-level HWND.
    if !unsafe { IsWindowVisible(hwnd) }.as_bool() {
        return BOOL(1);
    }
    let mut pid = 0u32;
    // SAFETY: [Buffer layout] pid is an initialized u32 out-parameter.
    let _tid = unsafe { GetWindowThreadProcessId(hwnd, Some(&raw mut pid)) };
    if let Some(name) = process_name(pid)
        && let Some(browser) = browser_label(&name)
    {
        // SAFETY: [Pointer lifetime/aliasing] EnumWindows invokes this callback serially.
        unsafe { &mut *ptr }.push((hwnd.0 as isize, browser));
    }
    BOOL(1)
}

fn browser_label(exe: &str) -> Option<&'static str> {
    match exe.to_ascii_lowercase().as_str() {
        "chrome" => Some("chrome"),
        "msedge" => Some("edge"),
        "firefox" => Some("firefox"),
        "brave" => Some("brave"),
        "vivaldi" => Some("vivaldi"),
        "opera" => Some("opera"),
        _ => None,
    }
}

fn uia_error(error: Error) -> PlatformError {
    win_error("UI Automation browser tabs", error)
}

fn with_uia<T: Send>(
    work: impl FnOnce(&a::IUIAutomation) -> Result<T, PlatformError> + Send,
) -> Result<T, PlatformError> {
    thread::scope(|scope| {
        thread::Builder::new()
            .name("friday-uia-tabs".to_owned())
            .spawn_scoped(scope, move || {
                // SAFETY: [Ownership] Initializes COM MTA on a dedicated worker thread.
                unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) }
                    .ok()
                    .map_err(uia_error)?;
                let class = a::CUIAutomation;
                // SAFETY: [COM lifetime] COM is initialized on this thread; no aggregation.
                let automation =
                    unsafe { CoCreateInstance(&raw const class, None, CLSCTX_INPROC_SERVER) }
                        .map_err(uia_error);
                let result = automation.and_then(|uia| work(&uia));
                // SAFETY: [Ownership] Balances CoInitializeEx on this worker thread.
                unsafe { CoUninitialize() };
                result
            })
            .map_err(|error| PlatformError::failed("start UIA tabs worker", error))?
            .join()
            .map_err(|_| PlatformError::failed("UIA tabs worker", "worker panicked"))?
    })
}
