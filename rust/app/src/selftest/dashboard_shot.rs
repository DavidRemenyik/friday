use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};
use std::thread;
use std::time::Duration;

use friday_core::account::Account;
use friday_core::selftest::SelftestContext;
use friday_platform::{CaptureRequest, DisplayId};
use tauri::{AppHandle, Listener, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

use super::dashboard_seed::{ALL_PAGES, seed_scratch_state};
use super::png::{crop_rgba, write_rgba_png};
use super::window;
use crate::dashboard::{self, DashboardState};
use crate::platform::Host;

struct ShotOptions {
    pages: Vec<String>,
    out_path: Option<PathBuf>,
    appearance: String,
}

fn parse_args(args: &[String]) -> Result<ShotOptions, String> {
    let mut page_arg: Option<String> = None;
    let mut out_path: Option<PathBuf> = None;
    let mut appearance = "dark".to_owned();
    let mut i = 0;
    while let Some(arg) = args.get(i) {
        if arg == "--appearance"
            && let Some(val) = args.get(i + 1)
        {
            appearance = if val.eq_ignore_ascii_case("light") {
                "light".to_owned()
            } else {
                "dark".to_owned()
            };
            i += 2;
            continue;
        }
        if page_arg.is_none() && !arg.starts_with('-') {
            let lower = arg.to_ascii_lowercase();
            if lower == "all" || ALL_PAGES.contains(&lower.as_str()) {
                page_arg = Some(lower);
                i += 1;
                continue;
            }
            let is_png = Path::new(arg)
                .extension()
                .is_some_and(|ext| ext.eq_ignore_ascii_case("png"));
            if !arg.contains('/') && !arg.contains('\\') && !is_png {
                return Err(format!("dashboard-shot: unknown page '{arg}'"));
            }
        }
        if out_path.is_none() && !arg.starts_with('-') {
            out_path = Some(PathBuf::from(arg));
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
            eprintln!("{msg}");
            return false;
        }
    };
    let passed = Arc::new(AtomicBool::new(false));
    let worker_passed = Arc::clone(&passed);
    let home = ctx.home.clone();
    let settings = Arc::clone(&ctx.settings);
    let fallback_dir = ctx.home.join("dashboard-shots");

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
            let dash = Arc::new(DashboardState::new(
                home.clone(),
                Arc::clone(&settings),
                account,
                None,
            )?);
            seed_scratch_state(&dash);
            app.manage(dash);
            let handle = app.handle().clone();
            let flag = Arc::clone(&worker_passed);
            thread::spawn(move || {
                let ok = capture_pages(&handle, &opts, &fallback_dir);
                flag.store(ok, Ordering::Release);
                handle.exit(i32::from(!ok));
            });
            Ok(())
        });

    let Ok(app) = builder.build(tauri::generate_context!()) else {
        eprintln!("dashboard-shot: tauri build failed");
        return false;
    };
    let _exit = app.run_return(|_, _| {});
    passed.load(Ordering::Acquire)
}

fn capture_pages(handle: &AppHandle, opts: &ShotOptions, fallback_dir: &Path) -> bool {
    let Ok(host) = Host::connect() else {
        eprintln!("dashboard-shot: platform unavailable");
        return false;
    };
    let Ok(displays) = host.screen().displays() else {
        return false;
    };
    let Some(primary) = displays.first().cloned() else {
        return false;
    };
    for page in &opts.pages {
        let target = if opts.pages.len() == 1 {
            opts.out_path
                .clone()
                .unwrap_or_else(|| fallback_dir.join(format!("{page}.png")))
        } else {
            opts.out_path
                .clone()
                .unwrap_or_else(|| fallback_dir.to_path_buf())
                .join(format!("{page}.png"))
        };
        if !capture_one(handle, &host, primary.id, page, &opts.appearance, &target) {
            return false;
        }
    }
    true
}

fn capture_one(
    handle: &AppHandle,
    host: &Host,
    display_id: DisplayId,
    page: &str,
    appearance: &str,
    out: &Path,
) -> bool {
    let (ready_tx, ready_rx) = mpsc::channel::<()>();
    let listener_id = handle.listen("dashboard-ready", move |_| {
        let _sent = ready_tx.send(());
    });
    let Ok(win) = open_shot_window(handle, page, appearance) else {
        handle.unlisten(listener_id);
        return false;
    };
    let ready = ready_rx.recv_timeout(Duration::from_secs(15)).is_ok();
    handle.unlisten(listener_id);
    if !ready {
        window::close(handle, &win);
        eprintln!("dashboard-shot: timed out waiting for dashboard-ready on page {page}");
        return false;
    }
    let Ok(metrics) = window::read_metrics(handle, &win) else {
        window::close(handle, &win);
        return false;
    };
    let Ok(frame) = host.screen().capture(CaptureRequest {
        display: Some(display_id),
        cursor: false,
    }) else {
        window::close(handle, &win);
        return false;
    };
    window::close(handle, &win);
    let x = u32::try_from(metrics.origin.x.max(0)).unwrap_or(0);
    let y = u32::try_from(metrics.origin.y.max(0)).unwrap_or(0);
    let (cw, ch, rgba) = crop_rgba(
        &frame.rgba,
        frame.width,
        frame.height,
        x,
        y,
        metrics.size.width.min(frame.width),
        metrics.size.height.min(frame.height),
    );
    write_rgba_png(out, cw, ch, &rgba).is_ok_and(|()| {
        println!("shot: {}", out.display());
        true
    })
}

fn open_shot_window(
    handle: &AppHandle,
    page: &str,
    appearance: &str,
) -> Result<WebviewWindow, String> {
    let (tx, rx) = mpsc::channel();
    let app = handle.clone();
    let url = format!("index.html?view=dashboard&page={page}&appearance={appearance}");
    handle
        .run_on_main_thread(move || {
            let builder =
                WebviewWindowBuilder::new(&app, "dashboard-shot", WebviewUrl::App(url.into()))
                    .title("Friday Dashboard")
                    .inner_size(920.0, 700.0)
                    .decorations(true)
                    .focused(false);
            #[cfg(not(target_os = "macos"))]
            let builder = if let Some(dir) = crate::island::webview_data_dir() {
                builder.data_directory(dir)
            } else {
                builder
            };
            let _sent = tx.send(builder.build().map_err(|e| format!("open dashboard: {e}")));
        })
        .map_err(|e| format!("schedule open dashboard: {e}"))?;
    rx.recv()
        .map_err(|e| format!("receive dashboard window: {e}"))?
}
