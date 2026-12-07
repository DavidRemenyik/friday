#[cfg(target_os = "linux")]
#[path = "island/layer_shell.rs"]
mod system;
#[cfg(not(target_os = "linux"))]
#[path = "island/pointer_watch.rs"]
mod system;

use serde::Deserialize;
use tauri::{AppHandle, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

const LABEL: &str = "island";
const WIDTH: f64 = 720.0;
const HEIGHT: f64 = 420.0;

/// A clickable part of the island page, in whole CSS pixels from the window's top left.
#[derive(Debug, Clone, Copy, Deserialize)]
pub(crate) struct HitRect {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
}

pub(crate) fn open(app: &AppHandle) -> tauri::Result<WebviewWindow> {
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

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri hands command arguments over by value"
)]
pub(crate) fn set_interactive(window: WebviewWindow, rects: Vec<HitRect>) -> Result<(), String> {
    system::set_interactive(&window, rects).map_err(|error| error.to_string())
}
