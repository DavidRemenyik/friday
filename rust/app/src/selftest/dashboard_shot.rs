use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use friday_core::account::Account;
use friday_core::selftest::SelftestContext;
use friday_platform::{CaptureRequest, DisplayId};
use serde_json::Value;
use tauri::{
    AppHandle, Emitter, Listener, Manager, RunEvent, WebviewUrl, WebviewWindow,
    WebviewWindowBuilder,
};

use super::dashboard_seed::{ALL_PAGES, seed_scratch_state};
#[cfg(not(target_os = "linux"))]
use super::png::crop_rgba;
use super::png::write_rgba_png;
use super::window;
use crate::dashboard::{self, DASHBOARD_WINDOW_LABEL, DashboardState};
use crate::platform::Host;

#[derive(Clone)]
struct ShotOptions {
    pages: Vec<String>,
    out_path: Option<PathBuf>,
    appearance: &'static str,
}

fn parse_args(args: &[String]) -> Result<ShotOptions, String> {
    let mut appearance = "dark";
    let (mut page_arg, mut out_path, mut i) = (None, None, 0);
    while let Some(arg) = args.get(i) {
        if arg == "--appearance" && i + 1 < args.len() {
            if args
                .get(i + 1)
                .is_some_and(|v| v.eq_ignore_ascii_case("light"))
            {
                appearance = "light";
            }
            i += 2;
            continue;
        }
        if !arg.starts_with('-') {
            let lower = arg.to_ascii_lowercase();
            let is_png = Path::new(arg)
                .extension()
                .is_some_and(|e| e.eq_ignore_ascii_case("png"));
            if page_arg.is_none() && (lower == "all" || ALL_PAGES.contains(&lower.as_str())) {
                page_arg = Some(lower);
            } else if page_arg.is_none() && !arg.contains(['/', '\\']) && !is_png {
                return Err(format!("unknown page '{arg}'"));
            } else if out_path.is_none() {
                out_path = Some(PathBuf::from(arg));
            }
        }
        i += 1;
    }
    let pages = match page_arg.as_deref() {
        Some("all") => ALL_PAGES.iter().map(|s| (*s).to_owned()).collect(),
        Some(one) => vec![one.to_owned()],
        None => vec!["home".to_owned()],
    };
    Ok(ShotOptions {
        pages,
        out_path,
        appearance,
    })
}

pub(crate) fn run(ctx: &SelftestContext) -> bool {
    if std::env::var_os("FRIDAY_HOME").is_none() {
        eprintln!("dashboard-shot requires scratch FRIDAY_HOME");
        return false;
    }
    let opts = match parse_args(&ctx.args) {
        Ok(o) => o,
        Err(msg) => {
            eprintln!("dashboard-shot: {msg}");
            return false;
        }
    };
    let (home, settings) = (ctx.home.clone(), Arc::clone(&ctx.settings));
    let fallback_dir = ctx.home.join("dashboard-shots");
    let (passed, started) = (Arc::new(AtomicBool::new(false)), AtomicBool::new(false));
    let worker_passed = Arc::clone(&passed);

    let builder = tauri::Builder::default()
        .plugin(tauri_plugin_opener::init())
        .invoke_handler(tauri::generate_handler![
            dashboard::commands_core::dashboard_home,
            dashboard::commands_core::dashboard_timeline_get,
            dashboard::commands_core::dashboard_reminders_get,
            dashboard::commands_memory::dashboard_memory_get,
            dashboard::commands_friday::dashboard_voice_get,
            dashboard::commands_friday::dashboard_appearance_get,
            dashboard::commands_store::dashboard_store_get,
            dashboard::commands_connections::dashboard_connections_get,
            dashboard::commands_agents::dashboard_agents_get,
            dashboard::commands_account::dashboard_account_get,
            dashboard::commands_system::dashboard_privacy_get,
            dashboard::commands_system::dashboard_updates_get,
            dashboard::commands_system::dashboard_help_get,
        ])
        .setup(move |app| {
            let account = Arc::new(
                Account::from_home_and_settings(&home, Arc::clone(&settings))
                    .map_err(std::io::Error::other)?,
            );
            let dash = Arc::new(DashboardState::new(home, settings, account, None)?);
            seed_scratch_state(&dash);
            app.manage(dash);
            Ok(())
        });

    let Ok(app) = builder.build(tauri::generate_context!()) else {
        eprintln!("dashboard-shot: tauri build failed");
        return false;
    };
    let _exit = app.run_return(move |handle, event| {
        if !matches!(event, RunEvent::Ready) || started.swap(true, Ordering::AcqRel) {
            return;
        }
        let (h, flag) = (handle.clone(), Arc::clone(&worker_passed));
        let (run_opts, dir) = (opts.clone(), fallback_dir.clone());
        thread::spawn(move || {
            let res = capture_pages(&h, &run_opts, &dir);
            if let Err(ref err) = res {
                eprintln!("dashboard-shot: {err}");
            }
            flag.store(res.is_ok(), Ordering::Release);
            h.exit(i32::from(res.is_err()));
        });
    });
    passed.load(Ordering::Acquire)
}

fn capture_pages(
    handle: &AppHandle,
    opts: &ShotOptions,
    fallback_dir: &Path,
) -> Result<(), String> {
    let host = Host::connect().map_err(|e| format!("platform unavailable: {e}"))?;
    let Some(primary) = host
        .screen()
        .displays()
        .ok()
        .and_then(|d| d.into_iter().next())
    else {
        return Err("no display".to_owned());
    };
    let first_page = opts.pages.first().ok_or_else(|| "no pages".to_owned())?;

    let (ready_tx, ready_rx) = mpsc::channel::<String>();
    let listener_id = handle.listen("dashboard-ready", move |event| {
        let page = serde_json::from_str::<Value>(event.payload())
            .ok()
            .and_then(|v| v.get("page").and_then(Value::as_str).map(str::to_owned))
            .unwrap_or_default();
        let _sent = ready_tx.send(page);
    });
    let win = open_shot_window(handle, first_page, opts.appearance)
        .inspect_err(|_| handle.unlisten(listener_id))?;
    let result = opts.pages.iter().enumerate().try_for_each(|(idx, page)| {
        if idx > 0 {
            win.emit("dashboard-navigate", page)
                .map_err(|e| format!("navigate to {page}: {e}"))?;
        }
        if !wait_for_ready(&ready_rx, page, Duration::from_secs(15)) {
            return Err(format!(
                "timed out waiting for dashboard-ready on page {page}"
            ));
        }
        let target = match (&opts.out_path, opts.pages.len()) {
            (Some(p), 1) => p.clone(),
            (Some(p), _) => p.join(format!("{page}.png")),
            (None, _) => fallback_dir.join(format!("{page}.png")),
        };
        capture_window(&host, primary.id, handle, &win, &target)
    });
    handle.unlisten(listener_id);
    window::close(handle, &win);
    result
}

fn wait_for_ready(rx: &mpsc::Receiver<String>, expected: &str, timeout: Duration) -> bool {
    let deadline = Instant::now() + timeout;
    while let Some(rem) = deadline.checked_duration_since(Instant::now()) {
        match rx.recv_timeout(rem) {
            Ok(page) if page.is_empty() || page == expected => return true,
            Ok(_) => {}
            Err(_) => return false,
        }
    }
    false
}

fn capture_window(
    host: &Host,
    display_id: DisplayId,
    handle: &AppHandle,
    win: &WebviewWindow,
    out: &Path,
) -> Result<(), String> {
    let req = CaptureRequest {
        display: Some(display_id),
        cursor: false,
    };
    let frame = host
        .screen()
        .capture(req)
        .map_err(|e| format!("screen capture: {e}"))?;
    #[cfg(target_os = "linux")]
    {
        let (_h, _w) = (handle, win);
        write_rgba_png(out, frame.width, frame.height, &frame.rgba)?;
    }
    #[cfg(not(target_os = "linux"))]
    {
        let m = window::read_metrics(handle, win)?;
        let x = u32::try_from(m.origin.x.max(0)).unwrap_or(0);
        let y = u32::try_from(m.origin.y.max(0)).unwrap_or(0);
        let (cw, ch, rgba) = crop_rgba(
            &frame.rgba,
            frame.width,
            frame.height,
            x,
            y,
            m.size.width.min(frame.width),
            m.size.height.min(frame.height),
        );
        write_rgba_png(out, cw, ch, &rgba)?;
    }
    println!("shot: {}", out.display());
    Ok(())
}

fn open_shot_window(
    handle: &AppHandle,
    page: &str,
    appearance: &str,
) -> Result<WebviewWindow, String> {
    let (tx, rx) = mpsc::channel();
    let app = handle.clone();
    let url = WebviewUrl::App(
        format!("index.html?view=dashboard&page={page}&appearance={appearance}").into(),
    );
    handle
        .run_on_main_thread(move || {
            let builder = WebviewWindowBuilder::new(&app, DASHBOARD_WINDOW_LABEL, url)
                .title("Friday Dashboard")
                .inner_size(920.0, 700.0)
                .decorations(true)
                .focused(false);
            #[cfg(not(target_os = "macos"))]
            let builder = match crate::island::webview_data_dir() {
                Some(dir) => builder.data_directory(dir),
                None => builder,
            };
            let _sent = tx.send(builder.build().map_err(|e| format!("open dashboard: {e}")));
        })
        .map_err(|e| format!("schedule open dashboard: {e}"))?;
    rx.recv()
        .map_err(|e| format!("receive dashboard window: {e}"))?
}
