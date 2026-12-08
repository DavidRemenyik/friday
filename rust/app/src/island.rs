#[cfg(target_os = "linux")]
#[path = "island/layer_shell.rs"]
mod system;
#[cfg(not(target_os = "linux"))]
#[path = "island/pointer_watch.rs"]
mod system;

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, PoisonError};

use friday_core::log::Log;
use serde::Deserialize;
use tauri::webview::PageLoadEvent;
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent};

use crate::bridge::{self, IslandInboundCommand};
use crate::island_heads::ScreenRect;

const LABEL: &str = "island";
const WIDTH: f64 = 720.0;
const HEIGHT: f64 = 680.0;

#[derive(Default)]
struct Hits(Mutex<HashMap<String, Vec<HitRect>>>);

#[derive(Default)]
struct IslandFocus {
    composer_open: AtomicBool,
    initial_state_synced: AtomicBool,
}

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

pub(crate) fn webview_data_dir() -> Option<PathBuf> {
    let home = std::env::var_os("FRIDAY_HOME").filter(|value| !value.is_empty())?;
    Some(PathBuf::from(home).join("webview"))
}

pub(crate) fn open(app: &AppHandle) -> tauri::Result<WebviewWindow> {
    if app.try_state::<Hits>().is_none() {
        app.manage(Hits::default());
    }
    if app.try_state::<IslandFocus>().is_none() {
        app.manage(IslandFocus::default());
    }
    let page_load_app = app.clone();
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
        .visible(false)
        .on_page_load(move |_window, payload| {
            if payload.event() == PageLoadEvent::Finished {
                bridge::emit_current_state(&page_load_app);
            }
        });
    #[cfg(not(target_os = "macos"))]
    let builder = {
        let builder = builder.transparent(true);
        if let Some(dir) = webview_data_dir() {
            builder.data_directory(dir)
        } else {
            builder
        }
    };
    let window = builder.build()?;
    let focus_app = app.clone();
    window.on_window_event(move |event| {
        if let WindowEvent::Focused(false) = event
            && let Some(focus) = focus_app.try_state::<IslandFocus>()
            && focus.composer_open.load(Ordering::Acquire)
        {
            Log::write("island: lost focus while composer open; closing composer");
            bridge::send_island_command(
                &focus_app,
                &IslandInboundCommand::CloseCompose {
                    dismiss_viewed_finished: Some(true),
                },
            );
        }
    });
    system::place(&window)?;
    window.show()?;
    Ok(window)
}

pub(crate) fn open_head(
    app: &AppHandle,
    label: &str,
    frame: ScreenRect,
) -> tauri::Result<WebviewWindow> {
    if app.try_state::<Hits>().is_none() {
        app.manage(Hits::default());
    }
    let builder = WebviewWindowBuilder::new(app, label, WebviewUrl::App("index.html".into()))
        .title("Friday Agent")
        .inner_size(WIDTH, HEIGHT)
        .position(frame.x, frame.y)
        .decorations(false)
        .shadow(false)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .focused(false)
        .focusable(false)
        .visible(false);
    #[cfg(not(target_os = "macos"))]
    let builder = {
        let builder = builder.transparent(true);
        if let Some(dir) = webview_data_dir() {
            builder.data_directory(dir)
        } else {
            builder
        }
    };
    let window = builder.build()?;
    system::place(&window)?;
    window.show()?;
    Ok(window)
}

pub(crate) fn set_composer_focus(app: &AppHandle, open: bool) {
    if let Some(focus) = app.try_state::<IslandFocus>() {
        let prev = focus.composer_open.swap(open, Ordering::AcqRel);
        if prev == open {
            return;
        }
    }
    let Some(window) = app.get_webview_window(LABEL) else {
        return;
    };
    if let Err(err) = system::set_keyboard_focus(&window, open) {
        Log::write(&format!("island: set_keyboard_focus({open}) failed: {err}"));
    }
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
    if window.label() == LABEL
        && let Some(focus) = window.try_state::<IslandFocus>()
        && !focus.initial_state_synced.swap(true, Ordering::AcqRel)
    {
        bridge::emit_current_state(window.app_handle());
    }
    if let Some(hits) = window.try_state::<Hits>() {
        hits.0
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .insert(window.label().to_owned(), rects.clone());
    }
    system::set_interactive(&window, rects).map_err(|error| error.to_string())
}
