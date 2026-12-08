use std::f64::consts::PI;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::Duration;

use friday_core::screen::{
    LassoPoint, LassoState, decode_rgba, encode_jpeg, encode_png, has_stroke, mark_jpeg,
};
use friday_core::selftest::SelftestContext;
use friday_platform::{CaptureOptions, OwnWindows, Rect};
use tauri::{AppHandle, RunEvent};

use super::color_box::{
    BOX_SCHEME, BoxWindowSpec, close_box_window, handle_box_request, open_box_window,
};
use crate::lasso_overlay::LassoOverlayWindow;
use crate::platform::Host;

pub(super) fn run(ctx: &SelftestContext) -> bool {
    let out_dir = ctx
        .args
        .iter()
        .find(|a| !a.starts_with('-'))
        .map_or_else(|| ctx.home.join("shots"), PathBuf::from);
    let passed = Arc::new(AtomicBool::new(false));
    let worker_passed = Arc::clone(&passed);

    let builder = tauri::Builder::default()
        .register_uri_scheme_protocol(BOX_SCHEME, |_ctx, request| handle_box_request(&request));

    let app = match builder.build(tauri::generate_context!()) {
        Ok(app) => app,
        Err(err) => {
            eprintln!("lasso: tauri build failed: {err}");
            return false;
        }
    };
    let started = AtomicBool::new(false);
    let _exit = app.run_return(move |handle, event| match event {
        RunEvent::Ready if !started.swap(true, Ordering::AcqRel) => {
            let worker_handle = handle.clone();
            let flag = Arc::clone(&worker_passed);
            let dir = out_dir.clone();
            thread::spawn(move || {
                let ok = run_async(&worker_handle, &dir);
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

fn run_async(handle: &AppHandle, out_dir: &Path) -> bool {
    let Ok(rt) = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    else {
        return false;
    };
    rt.block_on(execute(handle, out_dir))
}

async fn execute(handle: &AppHandle, out_dir: &Path) -> bool {
    let (open_arc, jitter_pts, mark_ok) = verify_mark_pixels(out_dir);
    let (live_blue, live_open, kept, dropped_jitter) =
        verify_live_overlay(handle, out_dir, &open_arc, &jitter_pts).await;
    eprintln!(
        "lasso: mark_ok={mark_ok} live_blue={live_blue} live_open={live_open} kept={kept} dropped_jitter={dropped_jitter}"
    );
    mark_ok && live_blue && live_open && kept && dropped_jitter
}

fn verify_mark_pixels(out_dir: &Path) -> (Vec<LassoPoint>, Vec<LassoPoint>, bool) {
    let loop_pts: Vec<LassoPoint> = (0..=40)
        .map(|i| {
            let a = f64::from(i) / 40.0 * 2.0 * PI;
            LassoPoint::new(600.0 + 150.0 * a.cos(), 400.0 + 100.0 * a.sin())
        })
        .collect();
    let line_pts: Vec<LassoPoint> = (0..=20)
        .map(|i| LassoPoint::new(200.0 + f64::from(i) * 10.0, 300.0))
        .collect();
    let jitter_pts: Vec<LassoPoint> = (0..=4)
        .map(|i| LassoPoint::new(500.0 + f64::from(i) * 2.0, 500.0 + f64::from(i % 2) * 2.0))
        .collect();
    let open_arc: Vec<LassoPoint> = (0..=20)
        .map(|i| {
            let a = f64::from(i) / 20.0 * PI;
            LassoPoint::new(600.0 + 150.0 * a.cos(), 400.0 + 100.0 * a.sin())
        })
        .collect();

    let white = vec![255u8; 1280 * 800 * 4];
    let ok = encode_jpeg(&white, 1280, 800, 90)
        .ok()
        .and_then(|jpeg| {
            mark_jpeg(
                &jpeg,
                &open_arc,
                Rect {
                    x: 0.0,
                    y: 0.0,
                    width: 1280.0,
                    height: 800.0,
                },
                90,
            )
        })
        .and_then(|marked| decode_rgba(&marked).ok())
        .is_some_and(|(mw, mh, mrgba)| {
            let _created = std::fs::create_dir_all(out_dir);
            if let Ok(png) = encode_png(&mrgba, mw, mh) {
                let _saved = std::fs::write(out_dir.join("lasso-marked.png"), png);
            }
            let on_arc = sample_rgb(&mrgba, mw, 600, 500);
            let chord_mid = sample_rgb(&mrgba, mw, 600, 400);
            let mark_blue = on_arc.is_some_and(|[r, _, b]| b > 200 && r < 120);
            let mark_open = chord_mid.is_some_and(|[r, g, b]| r > 235 && g > 235 && b > 235);
            has_stroke(&loop_pts)
                && has_stroke(&line_pts)
                && has_stroke(&open_arc)
                && !has_stroke(&jitter_pts)
                && mark_blue
                && mark_open
        });
    (open_arc, jitter_pts, ok)
}

async fn verify_live_overlay(
    handle: &AppHandle,
    out_dir: &Path,
    open_arc: &[LassoPoint],
    jitter_pts: &[LassoPoint],
) -> (bool, bool, bool, bool) {
    let Ok(host) = Host::connect() else {
        return (false, false, false, false);
    };
    let Ok(displays) = host.screen().displays() else {
        return (false, false, false, false);
    };
    let Some(primary) = displays.first().cloned() else {
        return (false, false, false, false);
    };

    let backdrop_spec = BoxWindowSpec {
        label: "lasso-backdrop".to_owned(),
        title: "Friday Lasso Backdrop".to_owned(),
        hex: "ffffff".to_owned(),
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
            eprintln!("lasso: open backdrop failed: {err}");
            return (false, false, false, false);
        }
    };
    let overlay = match LassoOverlayWindow::open(handle.clone(), primary.clone()) {
        Ok(overlay) => overlay,
        Err(err) => {
            eprintln!("lasso: open overlay failed: {err}");
            close_box_window(handle, &backdrop_win, &backdrop_spec);
            return (false, false, false, false);
        }
    };
    if !overlay.wait_ready(Duration::from_secs(20)).await {
        overlay.close();
        close_box_window(handle, &backdrop_win, &backdrop_spec);
        return (false, false, false, false);
    }

    let state = LassoState::default();
    let scaled_arc: Vec<LassoPoint> = open_arc
        .iter()
        .map(|p| {
            LassoPoint::new(
                primary.bounds.x + p.x / 1280.0 * primary.bounds.width,
                primary.bounds.y + p.y / 800.0 * primary.bounds.height,
            )
        })
        .collect();
    if let Some(&first) = scaled_arc.first() {
        state.begin(first);
    }
    for &pt in scaled_arc.iter().skip(1) {
        state.add(pt);
    }
    overlay.draw(&state.points(), "#38b6ff");
    tokio::time::sleep(Duration::from_millis(350)).await;

    let (live_blue, live_open) = match host.screen().capture_with(CaptureOptions {
        display: Some(primary.id),
        cursor: false,
        own_windows: OwnWindows::Include,
    }) {
        Ok(frame) => {
            if let Ok(png) = encode_png(&frame.rgba, frame.width, frame.height) {
                let path = out_dir.join("lasso-overlay.png");
                let _saved =
                    tokio::task::spawn_blocking(move || save_png_blocking(&path, &png)).await;
            }
            let arc_x = frame.width * 600 / 1280;
            let arc_y = frame.height * 500 / 800;
            let mid_y = frame.height * 400 / 800;
            let px_arc = sample_rgb(&frame.rgba, frame.width, arc_x, arc_y);
            let px_mid = sample_rgb(&frame.rgba, frame.width, arc_x, mid_y);
            eprintln!("lasso: live overlay arc={px_arc:?} chord_mid={px_mid:?}");
            (
                px_arc.is_some_and(|[r, _, b]| b > 150 && r < 140),
                px_mid.is_some_and(|[r, g, b]| r > 220 && g > 220 && b > 220),
            )
        }
        Err(err) => {
            eprintln!("lasso: overlay capture failed: {err}");
            (false, false)
        }
    };

    let kept = state.end().is_some();
    if let Some(&first) = jitter_pts.first() {
        state.begin(first);
    }
    for &pt in jitter_pts.iter().skip(1) {
        state.add(pt);
    }
    let dropped_jitter = state.end().is_none();
    overlay.clear();
    overlay.close();
    close_box_window(handle, &backdrop_win, &backdrop_spec);
    (live_blue, live_open, kept, dropped_jitter)
}

fn save_png_blocking(path: &Path, bytes: &[u8]) {
    let _written = std::fs::write(path, bytes);
}

fn sample_rgb(rgba: &[u8], width: u32, x: u32, y: u32) -> Option<[u8; 3]> {
    let idx = usize::try_from(y)
        .ok()?
        .checked_mul(usize::try_from(width).ok()?)?
        .checked_add(usize::try_from(x).ok()?)?
        .checked_mul(4)?;
    let slice = rgba.get(idx..idx + 3)?;
    Some([*slice.first()?, *slice.get(1)?, *slice.get(2)?])
}
