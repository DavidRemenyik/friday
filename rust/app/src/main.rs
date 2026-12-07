#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod console;
mod island;
mod platform;
mod selftest;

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

fn maybe_run_selftest() -> Option<i32> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let flag = args.iter().position(|arg| arg == "--selftest")?;
    console::attach_parent();
    let name = args.get(flag + 1).map_or("", String::as_str);
    let mut forwarded = Vec::with_capacity(args.len().saturating_sub(2));
    for (idx, arg) in args.iter().enumerate() {
        if idx != flag && idx != flag + 1 {
            forwarded.push(arg.clone());
        }
    }
    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
    {
        Ok(rt) => rt,
        Err(err) => {
            eprintln!("failed to start tokio runtime for selftest: {err}");
            println!("SELFTEST FAIL {name}");
            return Some(1);
        }
    };
    let mut registry = friday_core::selftest::Registry::with_builtins();
    selftest::register(&mut registry);
    Some(runtime.block_on(registry.run(name, &forwarded)))
}

fn main() -> tauri::Result<()> {
    #[cfg(target_os = "linux")]
    disable_nvidia_explicit_sync();
    if let Some(code) = maybe_run_selftest() {
        std::process::exit(code);
    }
    tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![island::set_interactive])
        .setup(|app| {
            island::open(app.handle())?;
            app.listen("island-pressed", |_| println!("ISLAND PRESSED"));
            Ok(())
        })
        .run(tauri::generate_context!())
}
