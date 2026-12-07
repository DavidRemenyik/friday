#[cfg(target_os = "linux")]
#[path = "island/layer_shell.rs"]
mod system;
#[cfg(not(target_os = "linux"))]
#[path = "island/pointer_watch.rs"]
mod system;

use std::collections::HashMap;
use std::sync::{Mutex, PoisonError};

use serde::Deserialize;
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

const LABEL: &str = "island";
const WIDTH: f64 = 720.0;
const HEIGHT: f64 = 420.0;

#[derive(Default)]
struct Hits(Mutex<HashMap<String, Vec<HitRect>>>);

/// A clickable part of the island page, in whole CSS pixels from the window's top left.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
pub(crate) struct HitRect {
    pub(crate) x: i32,
    pub(crate) y: i32,
    pub(crate) width: i32,
    pub(crate) height: i32,
}

#[cfg(not(target_os = "linux"))]
impl HitRect {
    pub(crate) fn contains(self, x: f64, y: f64) -> bool {
        let (left, top) = (f64::from(self.x), f64::from(self.y));
        x >= left
            && y >= top
            && x < left + f64::from(self.width)
            && y < top + f64::from(self.height)
    }
}

pub(crate) fn open(app: &AppHandle) -> tauri::Result<WebviewWindow> {
    if app.try_state::<Hits>().is_none() {
        app.manage(Hits::default());
    }
    let builder = WebviewWindowBuilder::new(app, LABEL, WebviewUrl::App("index.html".into()))
        .title("Friday")
        .inner_size(WIDTH, HEIGHT)
        .decorations(false)
        .shadow(false)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .focused(false)
        .focusable(false)
        .visible(false);
    #[cfg(not(target_os = "macos"))]
    let builder = builder.transparent(true);
    let window = builder.build()?;
    system::place(&window)?;
    window.show()?;
    Ok(window)
}

pub(crate) fn interactive_rects(window: &WebviewWindow) -> Vec<HitRect> {
    let Some(hits) = window.try_state::<Hits>() else {
        return Vec::new();
    };
    hits.0
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .get(window.label())
        .cloned()
        .unwrap_or_default()
}

#[cfg(not(target_os = "linux"))]
pub(crate) fn contains_point(window: &WebviewWindow, x: f64, y: f64) -> bool {
    let Some(hits) = window.try_state::<Hits>() else {
        return false;
    };
    let hits = hits.0.lock().unwrap_or_else(PoisonError::into_inner);
    hits.get(window.label())
        .is_some_and(|rects| rects.iter().any(|rect| rect.contains(x, y)))
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri hands command arguments over by value"
)]
pub(crate) fn set_interactive(window: WebviewWindow, rects: Vec<HitRect>) -> Result<(), String> {
    if let Some(hits) = window.try_state::<Hits>() {
        hits.0
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .insert(window.label().to_owned(), rects.clone());
    }
    system::set_interactive(&window, rects).map_err(|error| error.to_string())
}
