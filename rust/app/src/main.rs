#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod island;

use tauri::Listener;

/// NVIDIA's EGL turns on explicit sync for the window's surface; GTK then
/// commits a buffer without an acquire point and the compositor ends the
/// connection (Wayland error 71). Other drivers ignore the switch.
#[cfg(target_os = "linux")]
fn disable_nvidia_explicit_sync() {
    const SWITCH: &str = "__NV_DISABLE_EXPLICIT_SYNC";
    if std::env::var_os(SWITCH).is_none() {
        // SAFETY: called first in `main`, before any other thread can read the environment.
        unsafe { std::env::set_var(SWITCH, "1") };
    }
}

fn main() -> tauri::Result<()> {
    #[cfg(target_os = "linux")]
    disable_nvidia_explicit_sync();
    tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![island::set_interactive])
        .setup(|app| {
            island::open(app.handle())?;
            app.listen("island-pressed", |_| println!("ISLAND PRESSED"));
            Ok(())
        })
        .run(tauri::generate_context!())
}
