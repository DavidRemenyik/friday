use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;

use friday_platform::{BrowserTab, InstalledApp, WindowInfo};
use serde_json::{Value, json};

use crate::screen::display_layout::DisplayInfo;

pub fn squashed(text: &str) -> String {
    text.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(char::to_lowercase)
        .collect()
}

#[derive(Debug)]
pub enum AppMatch<'a> {
    Chosen(&'a InstalledApp),
    Ambiguous(Vec<String>),
    None,
}

pub fn select_app_match<'a>(
    wanted_squashed: &str,
    installed: &'a [InstalledApp],
    running_squashed: &BTreeSet<String>,
) -> AppMatch<'a> {
    let matches: Vec<&InstalledApp> = installed
        .iter()
        .filter(|app| squashed(&app.name).contains(wanted_squashed))
        .collect();
    if matches.is_empty() {
        return AppMatch::None;
    }
    let exact: Vec<&InstalledApp> = matches
        .iter()
        .copied()
        .filter(|app| squashed(&app.name) == wanted_squashed)
        .collect();
    let picked = if exact.len() == 1 {
        exact
    } else if matches.len() == 1 {
        matches.clone()
    } else {
        matches
            .iter()
            .copied()
            .filter(|app| running_squashed.contains(&squashed(&app.name)))
            .collect()
    };
    if picked.len() == 1
        && let Some(&app) = picked.first()
    {
        return AppMatch::Chosen(app);
    }
    AppMatch::Ambiguous(matches.into_iter().map(|a| a.name.clone()).collect())
}

pub fn format_list_open(
    displays: &[DisplayInfo],
    screen_in_view: usize,
    windows: &[WindowInfo],
) -> Value {
    let mut grouped: BTreeMap<String, Vec<&WindowInfo>> = BTreeMap::new();
    for win in windows {
        grouped.entry(win.app.clone()).or_default().push(win);
    }
    let multi_screen = displays.len() > 1;
    let apps: Vec<String> = grouped
        .into_iter()
        .map(|(app_name, wins)| format_app_entry(app_name, &wins, displays, multi_screen))
        .collect();
    let screens: Vec<&str> = displays.iter().map(|d| d.summary.as_str()).collect();
    json!({
        "screens": screens,
        "screen_in_view": screen_in_view,
        "apps": apps,
    })
}

fn format_app_entry(
    app_name: String,
    wins: &[&WindowInfo],
    displays: &[DisplayInfo],
    multi_screen: bool,
) -> String {
    let mut notes = Vec::new();
    if wins.iter().any(|w| w.focused) {
        notes.push("frontmost");
    }
    if wins.iter().all(|w| w.hidden) {
        notes.push("hidden");
    }
    let mut line = app_name;
    if !notes.is_empty() {
        let _written = write!(line, " ({})", notes.join(", "));
    }
    let rendered: Vec<String> = wins
        .iter()
        .take(12)
        .map(|w| format_window_entry(w, displays, multi_screen))
        .collect();
    line.push_str(": ");
    line.push_str(&rendered.join("; "));
    line
}

fn format_window_entry(win: &WindowInfo, displays: &[DisplayInfo], multi_screen: bool) -> String {
    let clean_title: String = win
        .title
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .take(70)
        .collect();
    let mut entry = format!("\"{clean_title}\"");
    if win.minimized {
        entry.push_str(" minimized");
    } else if multi_screen && let Some(bounds) = win.bounds {
        let cx = bounds.x + bounds.width * 0.5;
        let cy = bounds.y + bounds.height * 0.5;
        if let Some(d) = displays.iter().find(|d| {
            cx >= d.bounds.x
                && cx < d.bounds.x + d.bounds.width
                && cy >= d.bounds.y
                && cy < d.bounds.y + d.bounds.height
        }) {
            let _written = write!(entry, " on screen {}", d.number);
        }
    }
    entry
}

pub fn format_tabs(tabs: &[BrowserTab]) -> Value {
    if tabs.is_empty() {
        return json!({ "note": "No supported browser is running or no tabs are readable." });
    }
    let mut by_browser: BTreeMap<String, Vec<String>> = BTreeMap::new();
    for tab in tabs.iter().take(250) {
        let key = format!("{}_tabs", tab.browser.to_ascii_lowercase());
        let active_tag = if tab.active {
            " (active in its window)"
        } else {
            ""
        };
        let title: String = tab.title.chars().take(80).collect();
        let url: String = tab.url.chars().take(100).collect();
        let line = if url.is_empty() {
            format!("tab {}{active_tag}: {title}", tab.id)
        } else {
            format!("tab {}{active_tag}: {title} | {url}", tab.id)
        };
        by_browser.entry(key).or_default().push(line);
    }
    let mut map = serde_json::Map::new();
    for (k, v) in by_browser {
        map.insert(k, json!(v));
    }
    Value::Object(map)
}
