use std::collections::{HashMap, VecDeque};
use std::sync::{LazyLock, Mutex, PoisonError};
use std::time::{Duration, Instant};

use friday_platform::{BrowserTab, PlatformError};
use zbus::blocking::{Connection, Proxy};

use crate::atspi_windows::{
    ACCESSIBLE, COMPONENT, Object, ROOT, WHAT, accessibility_bus, bus_error, proxy,
};
use crate::invalid;

const ACTION: &str = "org.a11y.atspi.Action";
const TEXT: &str = "org.a11y.atspi.Text";
const STATE_SELECTED: u32 = 1 << 24;
const ROLE_PAGE_TAB: u32 = 37;
const ROLE_DOCUMENT_WEB: u32 = 91;
const ROLE_ENTRY: u32 = 77;

#[derive(Clone)]
struct TabRef {
    object: Object,
    window_title: String,
}

static TAB_CACHE: LazyLock<Mutex<HashMap<String, TabRef>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

pub(super) fn list_browser_tabs() -> Result<Vec<BrowserTab>, PlatformError> {
    let bus = accessibility_bus()?;
    let root = Proxy::new(&bus, "org.a11y.atspi.Registry", ROOT, ACCESSIBLE).map_err(bus_error)?;
    let apps: Vec<Object> = root.call("GetChildren", &()).map_err(bus_error)?;
    let mut tabs = Vec::new();
    let mut cache = HashMap::new();
    let deadline = Instant::now() + Duration::from_secs(3);

    for app_obj in apps {
        if Instant::now() >= deadline {
            break;
        }
        let Ok(app_proxy) = proxy(&bus, &app_obj, ACCESSIBLE) else {
            continue;
        };
        let app_name: String = app_proxy.get_property("Name").unwrap_or_default();
        let Some(browser) = browser_label(&app_name) else {
            continue;
        };
        let windows: Vec<Object> = app_proxy.call("GetChildren", &()).unwrap_or_default();
        for win in windows {
            scan_window_tabs(&bus, win, browser, deadline, &mut tabs, &mut cache);
        }
    }

    *TAB_CACHE.lock().unwrap_or_else(PoisonError::into_inner) = cache;
    Ok(tabs)
}

fn scan_window_tabs(
    bus: &Connection,
    win: Object,
    browser: &str,
    deadline: Instant,
    tabs: &mut Vec<BrowserTab>,
    cache: &mut HashMap<String, TabRef>,
) {
    let win_title: String = proxy(bus, &win, ACCESSIBLE)
        .ok()
        .and_then(|n| n.get_property("Name").ok())
        .unwrap_or_default();
    let mut active_url = String::new();
    let mut queue = VecDeque::from([win]);
    let mut visited = 0usize;
    while let Some(obj) = queue.pop_front() {
        if visited >= 1500 || tabs.len() >= 250 || Instant::now() >= deadline {
            break;
        }
        visited += 1;
        let Some((role, title, states, children)) = read_node_summary(bus, &obj) else {
            continue;
        };
        if role == ROLE_ENTRY && active_url.is_empty() {
            if let Ok(text_proxy) = proxy(bus, &obj, TEXT)
                && let Ok(text) = text_proxy.call::<_, _, String>("GetText", &(0i32, 200i32))
                && looks_like_url(&text)
            {
                active_url = text;
            }
            continue;
        }
        if role == ROLE_PAGE_TAB {
            let active = states.first().is_some_and(|s| s & STATE_SELECTED != 0);
            let id = format!("t{}", tabs.len() + 1);
            cache.insert(
                id.clone(),
                TabRef {
                    object: obj,
                    window_title: win_title.clone(),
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
            continue;
        }
        queue.extend(children);
    }
    if !active_url.is_empty() {
        for tab in tabs {
            if tab.active && tab.url.is_empty() && tab.browser == browser {
                tab.url.clone_from(&active_url);
            }
        }
    }
}

fn read_node_summary(
    bus: &Connection,
    obj: &Object,
) -> Option<(u32, String, Vec<u32>, Vec<Object>)> {
    let node = proxy(bus, obj, ACCESSIBLE).ok()?;
    let role: u32 = node.call("GetRole", &()).unwrap_or(0);
    if role == ROLE_DOCUMENT_WEB {
        return None;
    }
    let title = if role == ROLE_PAGE_TAB {
        node.get_property("Name").unwrap_or_default()
    } else {
        String::new()
    };
    let states = if role == ROLE_PAGE_TAB {
        node.call("GetState", &()).unwrap_or_default()
    } else {
        Vec::new()
    };
    let children = if role == ROLE_PAGE_TAB || role == ROLE_ENTRY {
        Vec::new()
    } else {
        node.call("GetChildren", &()).unwrap_or_default()
    };
    Some((role, title, states, children))
}

pub(super) fn switch_tab(id: &str, hyprland: bool) -> Result<(), PlatformError> {
    let tab = TAB_CACHE
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .get(id)
        .cloned()
        .ok_or_else(|| invalid(WHAT, "Unknown tab id; call list_tabs again"))?;
    let bus = accessibility_bus()?;
    let action = proxy(&bus, &tab.object, ACTION)?;
    let invoked: bool = action.call("DoAction", &(0i32,)).map_err(bus_error)?;
    if !invoked {
        return Err(invalid(WHAT, "Could not activate that browser tab"));
    }
    if hyprland && !tab.window_title.is_empty() {
        crate::hyprland::focus_window_by_title(&tab.window_title);
    } else if let Ok(comp) = proxy(&bus, &tab.object, COMPONENT) {
        let _focused: Result<bool, _> = comp.call("GrabFocus", &());
    }
    Ok(())
}

fn browser_label(app_name: &str) -> Option<&'static str> {
    let lower = app_name.to_ascii_lowercase();
    if lower.contains("chrome") || lower.contains("chromium") {
        Some("chrome")
    } else if lower.contains("firefox") || lower.contains("librewolf") || lower.contains("zen") {
        Some("firefox")
    } else if lower.contains("brave") {
        Some("brave")
    } else if lower.contains("edge") {
        Some("edge")
    } else if lower.contains("vivaldi") {
        Some("vivaldi")
    } else {
        None
    }
}

fn looks_like_url(text: &str) -> bool {
    let trimmed = text.trim();
    trimmed.starts_with("http://")
        || trimmed.starts_with("https://")
        || (trimmed.contains('.') && !trimmed.contains(' '))
}
