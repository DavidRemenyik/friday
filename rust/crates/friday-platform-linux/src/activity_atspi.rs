use std::collections::HashSet;
use std::time::{Duration, Instant};

use zbus::blocking::{Connection, Proxy};

use crate::atspi_windows::{ACCESSIBLE, Object, ROOT, bus_error, proxy};

const TEXT_IFACE: &str = "org.a11y.atspi.Text";
pub(super) const STATE_ACTIVE: u32 = 1 << 1;
const STATE_FOCUSED: u32 = 1 << 12;
const ROLE_DIALOG: u32 = 16;
const ROLE_FRAME: u32 = 23;
const ROLE_PUSH_BUTTON: u32 = 43;
const ROLE_PASSWORD_TEXT: u32 = 40;
const ROLE_ENTRY: u32 = 77;
const ROLE_DOCUMENT_WEB: u32 = 91;

const MAX_NODES: usize = 1_200;
const MAX_CONTENT_CHARS: usize = 12_000;
const MAX_CHILDREN: usize = 300;
const WALK_BUDGET: Duration = Duration::from_millis(400);

#[derive(Default)]
pub(super) struct ExtractedTree {
    pub(super) url: String,
    pub(super) content: String,
    pub(super) focus_role: String,
    pub(super) focus_label: String,
    pub(super) focus_secure: bool,
    pub(super) is_private: bool,
}

pub(super) fn find_atspi_frame(
    bus: &Connection,
    want_class: Option<&str>,
    want_title: Option<&str>,
) -> Option<(String, Object)> {
    let root = Proxy::new(bus, "org.a11y.atspi.Registry", ROOT, ACCESSIBLE)
        .map_err(bus_error)
        .ok()?;
    let apps: Vec<Object> = root.call("GetChildren", &()).ok()?;
    let mut fallback: Option<(String, Object)> = None;
    for app_obj in apps {
        let Ok(app_proxy) = proxy(bus, &app_obj, ACCESSIBLE) else {
            continue;
        };
        let app_name: String = app_proxy.get_property("Name").unwrap_or_default();
        if app_name.is_empty() {
            continue;
        }
        let children: Vec<Object> = app_proxy.call("GetChildren", &()).unwrap_or_default();
        for child in children {
            let (role, title, states) = {
                let Ok(node) = proxy(bus, &child, ACCESSIBLE) else {
                    continue;
                };
                let role: u32 = node.call("GetRole", &()).unwrap_or(0);
                if role != ROLE_FRAME && role != ROLE_DIALOG {
                    continue;
                }
                let title: String = node.get_property("Name").unwrap_or_default();
                let states: Vec<u32> = node.call("GetState", &()).unwrap_or_default();
                (role, title, states)
            };
            let _ = role;
            let active = states.first().is_some_and(|s| s & STATE_ACTIVE != 0);
            if let Some(target_title) = want_title {
                if !target_title.is_empty() && title == target_title {
                    return Some((app_name, child));
                }
                if active
                    && want_class.is_some_and(|c| {
                        app_name.eq_ignore_ascii_case(c)
                            || c.to_ascii_lowercase()
                                .contains(&app_name.to_ascii_lowercase())
                    })
                {
                    fallback = Some((app_name.clone(), child));
                }
            } else if active {
                return Some((app_name, child));
            }
        }
    }
    fallback
}

pub(super) fn walk_atspi_frame(bus: &Connection, root: Object, app_name: &str) -> ExtractedTree {
    let lower = app_name.to_ascii_lowercase();
    let is_browser = [
        "chrome", "chromium", "firefox", "brave", "edge", "vivaldi", "opera", "zen",
    ]
    .iter()
    .any(|b| lower.contains(b));
    let mut out = ExtractedTree::default();
    let mut lines = Vec::new();
    let mut seen = HashSet::new();
    let mut length = 0usize;
    let mut visited = 0usize;
    let mut stack = vec![root];
    let deadline = Instant::now() + WALK_BUDGET;

    while let Some(obj) = stack.pop() {
        if visited >= MAX_NODES || length >= MAX_CONTENT_CHARS || Instant::now() >= deadline {
            break;
        }
        visited = visited.saturating_add(1);
        let Ok(node) = proxy(bus, &obj, ACCESSIBLE) else {
            continue;
        };
        let role: u32 = node.call("GetRole", &()).unwrap_or(0);
        let role_name: String = node.call("GetRoleName", &()).unwrap_or_default();
        let is_secure = role == ROLE_PASSWORD_TEXT
            || role_name.to_ascii_lowercase().contains("password")
            || role_name.to_ascii_lowercase().contains("secure");
        let states: Vec<u32> = node.call("GetState", &()).unwrap_or_default();
        let focused = states.first().is_some_and(|s| s & STATE_FOCUSED != 0);
        if focused {
            out.focus_role.clone_from(&role_name);
            out.focus_secure = is_secure;
            let name: String = node.get_property("Name").unwrap_or_default();
            let desc: String = node.get_property("Description").unwrap_or_default();
            out.focus_label = [name, desc]
                .into_iter()
                .filter(|s| !s.trim().is_empty())
                .collect::<Vec<_>>()
                .join(" ");
        }
        if is_secure {
            continue;
        }
        let name: String = node.get_property("Name").unwrap_or_default();
        let desc: String = node.get_property("Description").unwrap_or_default();
        if is_browser && role == ROLE_PUSH_BUTTON && is_private_marker(&format!("{name} {desc}")) {
            out.is_private = true;
            out.content.clear();
            return out;
        }
        let text = if role == ROLE_DOCUMENT_WEB {
            String::new()
        } else {
            proxy(bus, &obj, TEXT_IFACE)
                .ok()
                .and_then(|t| t.call::<_, _, String>("GetText", &(0i32, 12_000i32)).ok())
                .unwrap_or_default()
        };
        if is_browser && out.url.is_empty() && role == ROLE_ENTRY && looks_like_url(text.trim()) {
            text.trim().clone_into(&mut out.url);
        }
        for candidate in [name, text, desc] {
            let trimmed = candidate.trim();
            if trimmed.chars().count() > 1 && seen.insert(trimmed.to_owned()) {
                length = length.saturating_add(trimmed.chars().count() + 1);
                lines.push(trimmed.to_owned());
            }
        }
        let children: Vec<Object> = node
            .call::<_, _, Vec<Object>>("GetChildren", &())
            .unwrap_or_default()
            .into_iter()
            .filter(|(_, p)| p.as_str() != "/org/a11y/atspi/null")
            .take(MAX_CHILDREN)
            .collect();
        stack.extend(children.into_iter().rev());
    }
    out.content = lines.join("\n");
    out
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
