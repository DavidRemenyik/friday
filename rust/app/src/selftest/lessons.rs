use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use friday_core::screen::{InkSink, LassoState, LessonStore, LessonsService, ScreenService};
use friday_core::selftest::SelftestContext;
use tauri::{AppHandle, RunEvent};

use super::color_box::{
    BOX_SCHEME, BoxWindowSpec, close_box_window, handle_box_request, open_box_window,
};
use super::lessons_verify::{Scripted3DModel, verify_3d_stream, verify_first_and_replay};
use crate::ink_overlay::TauriInkSink;
use crate::platform::Host;

pub(super) fn run(ctx: &SelftestContext) -> bool {
    let out_dir = ctx
        .args
        .iter()
        .find(|a| !a.starts_with('-'))
        .map_or_else(|| ctx.home.join("shots"), PathBuf::from);
    let lessons_dir = ctx.home.join("lessons");
    let passed = Arc::new(AtomicBool::new(false));
    let worker_passed = Arc::clone(&passed);

    let builder = tauri::Builder::default()
        .register_uri_scheme_protocol(BOX_SCHEME, |_ctx, request| handle_box_request(&request));

    let app = match builder.build(tauri::generate_context!()) {
        Ok(app) => app,
        Err(err) => {
            eprintln!("lessons: tauri build failed: {err}");
            return false;
        }
    };
    let started = AtomicBool::new(false);
    let _exit = app.run_return(move |handle, event| match event {
        RunEvent::Ready if !started.swap(true, Ordering::AcqRel) => {
            let worker_handle = handle.clone();
            let flag = Arc::clone(&worker_passed);
            let dir = out_dir.clone();
            let store_dir = lessons_dir.clone();
            thread::spawn(move || {
                let ok = run_async(&worker_handle, &dir, &store_dir);
                flag.store(ok, Ordering::Release);
                worker_handle.exit(i32::from(!ok));
            });
        }
        RunEvent::ExitRequested { api, code, .. } if code.is_none() => {
            api.prevent_exit();
        }
        _ => {}
    });
    passed.load(Ordering::Acquire)
}

fn run_async(handle: &AppHandle, out_dir: &Path, store_dir: &Path) -> bool {
    let Ok(rt) = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    else {
        eprintln!("lessons: tokio runtime failed");
        return false;
    };
    rt.block_on(execute(handle, out_dir, store_dir))
}

async fn execute(handle: &AppHandle, out_dir: &Path, store_dir: &Path) -> bool {
    let host = match Host::connect() {
        Ok(h) => h,
        Err(err) => {
            eprintln!("lessons: platform unavailable: {err}");
            return false;
        }
    };
    let Ok(displays) = host.screen().displays() else {
        eprintln!("lessons: display enumeration failed");
        return false;
    };
    let Some(primary) = displays.first().cloned() else {
        eprintln!("lessons: no display");
        return false;
    };

    let backdrop_spec = BoxWindowSpec {
        label: "lessons-backdrop".to_owned(),
        title: "Friday Lessons Backdrop".to_owned(),
        hex: "101522".to_owned(),
        x: primary.bounds.x,
        y: primary.bounds.y,
        width: primary.bounds.width,
        height: primary.bounds.height,
        always_on_top: false,
        layer_namespace: None,
        capture_visible: true,
    };
    let backdrop_win = match open_box_window(handle, &backdrop_spec) {
        Ok(win) => win,
        Err(err) => {
            eprintln!("lessons: failed to open backdrop: {err}");
            return false;
        }
    };

    let warm_start = Instant::now();
    let ink = match TauriInkSink::open(handle.clone(), host.screen_arc(), primary.clone()) {
        Ok(sink) => Arc::new(sink),
        Err(err) => {
            eprintln!("lessons: open ink overlay failed: {err}");
            close_box_window(handle, &backdrop_win, &backdrop_spec);
            return false;
        }
    };
    let warmed = ink.wait_ready(Duration::from_secs(20)).await;
    eprintln!(
        "lessons: prewarm ready={warmed} in {} ms",
        warm_start.elapsed().as_millis()
    );
    if !warmed {
        ink.close_window();
        close_box_window(handle, &backdrop_win, &backdrop_spec);
        return false;
    }

    let ok = verify_lessons(&host, &ink, out_dir, store_dir).await;
    ink.clear();
    ink.close_window();
    close_box_window(handle, &backdrop_win, &backdrop_spec);
    ok
}

async fn verify_lessons(
    host: &Host,
    ink: &Arc<TauriInkSink>,
    out_dir: &Path,
    store_dir: &Path,
) -> bool {
    let store = LessonStore::new(store_dir.to_path_buf());
    let screen = Arc::new(ScreenService::new(
        host.screen_arc(),
        Arc::new(LassoState::default()),
    ));
    let service = LessonsService::new(
        store.clone(),
        screen,
        Arc::clone(ink) as Arc<dyn InkSink>,
        Arc::new(Scripted3DModel),
    );

    let baseline_path = out_dir.join("lesson-baseline.png");
    let shot_a = out_dir.join("lesson-first.png");
    let shot_b = out_dir.join("lesson-replay.png");
    let shot_3d = out_dir.join("lesson-3d.png");

    tokio::time::sleep(Duration::from_millis(350)).await;
    if !ink.snapshot(&baseline_path).await {
        eprintln!("lessons: baseline snapshot failed");
        return false;
    }
    let baseline_bytes = fs::read(&baseline_path).unwrap_or_default();
    let before = store.saved().len();

    let Some(lines) = verify_first_and_replay(
        &service,
        ink,
        &store,
        before,
        &baseline_bytes,
        &shot_a,
        &shot_b,
    )
    .await
    else {
        return false;
    };
    let _ = lines;
    verify_3d_stream(&service, ink, &store, before, &baseline_bytes, &shot_3d).await
}
