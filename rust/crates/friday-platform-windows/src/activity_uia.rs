use std::collections::HashSet;
use std::thread;
use std::time::{Duration, Instant};

use friday_platform::PlatformError;
use windows::Win32::Foundation::HWND;
use windows::Win32::System::Com::{
    CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoUninitialize,
};
use windows::Win32::UI::Accessibility as a;
use windows::core::{BOOL, Error, Interface};

use crate::win_error;

const MAX_NODES: usize = 1_200;
const MAX_CONTENT_CHARS: usize = 12_000;
const MAX_CHILDREN: usize = 300;
const WALK_BUDGET: Duration = Duration::from_millis(400);

pub(super) struct UiaExtract {
    pub(super) url: String,
    pub(super) content: String,
    pub(super) focus_role: String,
    pub(super) focus_label: String,
    pub(super) focus_secure: bool,
    pub(super) is_private: bool,
}

pub(super) fn extract_window(raw_hwnd: usize, app_id: &str) -> Result<UiaExtract, PlatformError> {
    let app_id = app_id.to_owned();
    with_uia(move |automation| {
        let hwnd = HWND(std::ptr::with_exposed_provenance_mut(raw_hwnd));
        read_uia_window(automation, hwnd, &app_id)
    })
}

fn read_uia_window(
    automation: &a::IUIAutomation,
    hwnd: HWND,
    app_id: &str,
) -> Result<UiaExtract, PlatformError> {
    let (focus_role, focus_label, focus_secure) = read_focused_meta(automation);
    if focus_secure {
        return Ok(UiaExtract {
            url: String::new(),
            content: String::new(),
            focus_role,
            focus_label,
            focus_secure: true,
            is_private: false,
        });
    }
    // SAFETY: [COM lifetime] automation is live in this COM apartment.
    let Ok(root) = (unsafe { automation.ElementFromHandle(hwnd) }) else {
        return Ok(UiaExtract {
            url: String::new(),
            content: String::new(),
            focus_role,
            focus_label,
            focus_secure,
            is_private: false,
        });
    };
    // SAFETY: [COM lifetime] automation is live in this apartment.
    let walker = unsafe { automation.ControlViewWalker() }.map_err(uia_err)?;
    let is_browser = matches!(
        app_id,
        "chrome" | "msedge" | "firefox" | "brave" | "vivaldi" | "opera" | "chromium"
    );
    let mut url = String::new();
    let mut is_private = false;
    let mut lines = Vec::new();
    let mut seen = HashSet::new();
    let mut length = 0usize;
    let mut visited = 0usize;
    let mut stack = vec![root];
    let deadline = Instant::now() + WALK_BUDGET;

    while let Some(node) = stack.pop() {
        if visited >= MAX_NODES || length >= MAX_CONTENT_CHARS || Instant::now() >= deadline {
            break;
        }
        visited = visited.saturating_add(1);
        // SAFETY: [COM lifetime] node is a live UIA element in this apartment.
        if unsafe { node.CurrentIsPassword() }.is_ok_and(BOOL::as_bool) {
            continue;
        }
        // SAFETY: [COM lifetime] node is a live UIA element.
        let kind = unsafe { node.CurrentControlType() }.unwrap_or(a::UIA_CONTROLTYPE_ID(0));
        // SAFETY: [COM lifetime] node is a live UIA element.
        let name = unsafe { node.CurrentName() }
            .map(|s| s.to_string())
            .unwrap_or_default();
        if is_browser && kind == a::UIA_ButtonControlTypeId && is_private_marker(&name) {
            is_private = true;
            break;
        }
        let value = read_node_value(&node);
        if is_browser && url.is_empty() && kind == a::UIA_EditControlTypeId {
            let trimmed = value.trim();
            if looks_like_url(trimmed) {
                trimmed.clone_into(&mut url);
            }
        }
        for candidate in [name, value] {
            let trimmed = candidate.trim();
            if trimmed.chars().count() > 1 && seen.insert(trimmed.to_owned()) {
                length = length.saturating_add(trimmed.chars().count() + 1);
                lines.push(trimmed.to_owned());
            }
        }
        push_children(&walker, &node, &mut stack);
    }

    Ok(UiaExtract {
        url,
        content: if is_private {
            String::new()
        } else {
            lines.join("\n")
        },
        focus_role,
        focus_label,
        focus_secure,
        is_private,
    })
}

fn read_focused_meta(automation: &a::IUIAutomation) -> (String, String, bool) {
    // SAFETY: [COM lifetime] automation is live in this apartment.
    let Ok(focused) = (unsafe { automation.GetFocusedElement() }) else {
        return (String::new(), String::new(), false);
    };
    // SAFETY: [COM lifetime] focused is a live UIA element.
    let secure = unsafe { focused.CurrentIsPassword() }.is_ok_and(BOOL::as_bool);
    // SAFETY: [COM lifetime] focused is a live UIA element.
    let role = unsafe { focused.CurrentLocalizedControlType() }
        .map(|s| s.to_string())
        .unwrap_or_default();
    // SAFETY: [COM lifetime] focused is a live UIA element.
    let name = unsafe { focused.CurrentName() }
        .map(|s| s.to_string())
        .unwrap_or_default();
    // SAFETY: [COM lifetime] focused is a live UIA element.
    let help = unsafe { focused.CurrentHelpText() }
        .map(|s| s.to_string())
        .unwrap_or_default();
    let label = [name, help]
        .into_iter()
        .filter(|s| !s.trim().is_empty())
        .collect::<Vec<_>>()
        .join(" ");
    (role, label, secure)
}

fn read_node_value(node: &a::IUIAutomationElement) -> String {
    // SAFETY: [COM lifetime] node is a live UIA element already checked for password state.
    if let Ok(raw) = unsafe { node.GetCurrentPattern(a::UIA_ValuePatternId) }
        && let Ok(pat) = raw.cast::<a::IUIAutomationValuePattern>()
    {
        // SAFETY: [COM lifetime] pat is a live ValuePattern proxy.
        if let Ok(val) = unsafe { pat.CurrentValue() } {
            return val.to_string();
        }
    }
    // SAFETY: [COM lifetime] node is a live UIA element already checked for password state.
    if let Ok(raw) = unsafe { node.GetCurrentPattern(a::UIA_TextPatternId) }
        && let Ok(pat) = raw.cast::<a::IUIAutomationTextPattern>()
    {
        // SAFETY: [COM lifetime] pat is a live TextPattern proxy.
        if let Ok(range) = unsafe { pat.DocumentRange() } {
            // SAFETY: [COM lifetime] range is a live TextRange proxy; bounded to 12000 chars.
            if let Ok(text) = unsafe { range.GetText(12_000) } {
                return text.to_string();
            }
        }
    }
    String::new()
}

fn push_children(
    walker: &a::IUIAutomationTreeWalker,
    node: &a::IUIAutomationElement,
    stack: &mut Vec<a::IUIAutomationElement>,
) {
    let mut children = Vec::new();
    // SAFETY: [COM lifetime] walker and node belong to this COM apartment.
    let mut next = unsafe { walker.GetFirstChildElement(node) }.ok();
    while let Some(child) = next {
        if children.len() >= MAX_CHILDREN {
            break;
        }
        // SAFETY: [COM lifetime] walker and child belong to this COM apartment.
        next = unsafe { walker.GetNextSiblingElement(&child) }.ok();
        children.push(child);
    }
    stack.extend(children.into_iter().rev());
}

fn is_private_marker(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    lower.contains("incognito") || lower.contains("inkognito") || lower.contains("inprivate")
}

fn looks_like_url(text: &str) -> bool {
    !text.is_empty()
        && !text.contains(' ')
        && (text.starts_with("http://") || text.starts_with("https://") || text.contains('.'))
}

fn uia_err(error: Error) -> PlatformError {
    win_error("UI Automation activity capture", error)
}

fn with_uia<T: Send>(
    work: impl FnOnce(&a::IUIAutomation) -> Result<T, PlatformError> + Send,
) -> Result<T, PlatformError> {
    thread::scope(|scope| {
        thread::Builder::new()
            .name("friday-uia-activity".to_owned())
            .spawn_scoped(scope, move || {
                // SAFETY: [Ownership] Initializes COM MTA on a dedicated worker thread.
                unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) }
                    .ok()
                    .map_err(uia_err)?;
                let class = a::CUIAutomation;
                // SAFETY: [COM lifetime] COM is initialized on this thread; no aggregation.
                let automation =
                    unsafe { CoCreateInstance(&raw const class, None, CLSCTX_INPROC_SERVER) }
                        .map_err(uia_err);
                let result = automation.and_then(|uia| work(&uia));
                // SAFETY: [Ownership] Balances CoInitializeEx on this worker thread.
                unsafe { CoUninitialize() };
                result
            })
            .map_err(|error| PlatformError::failed("start UIA activity worker", error))?
            .join()
            .map_err(|_| PlatformError::failed("UIA activity worker", "worker panicked"))?
    })
}
