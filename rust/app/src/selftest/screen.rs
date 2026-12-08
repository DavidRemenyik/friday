use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use friday_core::selftest::SelftestContext;
use friday_platform::{CaptureOptions, Frame, OwnWindows};
use tauri::{AppHandle, RunEvent};

use super::color_box::{
    BOX_SCHEME, BoxWindowSpec, close_box_window, handle_box_request, open_box_window,
};
use super::png::write_rgba_png;
use crate::platform::Host;

const CAPTURE_WAIT: Duration = Duration::from_secs(6);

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
            eprintln!("screen: tauri build failed: {err}");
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
                let ok = execute(&worker_handle, &dir);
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

fn execute(handle: &AppHandle, out_dir: &Path) -> bool {
    let host = match Host::connect() {
        Ok(h) => h,
        Err(err) => {
            eprintln!("screen: platform unavailable: {err}");
            return false;
        }
    };
    let Ok(displays) = host.screen().displays() else {
        eprintln!("screen: enumerate displays failed");
        return false;
    };
    let Some(primary) = displays.first().cloned() else {
        eprintln!("screen: no display");
        return false;
    };

    let content_spec = BoxWindowSpec {
        label: "screen-content".to_owned(),
        title: "Friday Screen Content".to_owned(),
        hex: "ff00ff".to_owned(),
        x: primary.bounds.x + 80.0,
        y: primary.bounds.y + 120.0,
        width: 200.0,
        height: 200.0,
        always_on_top: true,
        layer_namespace: None,
        capture_visible: true,
    };
    let overlay_spec = BoxWindowSpec {
        label: "screen-overlay".to_owned(),
        title: "Friday Screen Overlay".to_owned(),
        hex: "00ffff".to_owned(),
        x: primary.bounds.x + 340.0,
        y: primary.bounds.y + 120.0,
        width: 200.0,
        height: 200.0,
        always_on_top: true,
        layer_namespace: Some("friday-test-overlay".to_owned()),
        capture_visible: false,
    };

    let content_win = match open_box_window(handle, &content_spec) {
        Ok(win) => win,
        Err(err) => {
            eprintln!("screen: failed to open content fixture: {err}");
            return false;
        }
    };
    let overlay_win = match open_box_window(handle, &overlay_spec) {
        Ok(win) => win,
        Err(err) => {
            close_box_window(handle, &content_win, &content_spec);
            eprintln!("screen: failed to open overlay fixture: {err}");
            return false;
        }
    };

    let result = verify_exclusion(&host, primary.id, out_dir);
    close_box_window(handle, &overlay_win, &overlay_spec);
    close_box_window(handle, &content_win, &content_spec);
    result
}

fn verify_exclusion(host: &Host, display_id: friday_platform::DisplayId, out_dir: &Path) -> bool {
    let deadline = Instant::now() + CAPTURE_WAIT;
    let mut included_frame: Option<Frame> = None;
    let mut overlay_pt = (0u32, 0u32);
    let mut content_pt = (0u32, 0u32);

    while Instant::now() < deadline {
        if let Ok(frame) = host.screen().capture_with(CaptureOptions {
            display: Some(display_id),
            cursor: false,
            own_windows: OwnWindows::Include,
        }) {
            if let (Some(c_pt), Some(o_pt)) =
                (find_color(&frame, is_magenta), find_color(&frame, is_cyan))
            {
                content_pt = c_pt;
                overlay_pt = o_pt;
                included_frame = Some(frame);
                break;
            }
        }
        thread::sleep(Duration::from_millis(120));
    }

    let Some(inc) = included_frame else {
        eprintln!(
            "screen: OwnWindows::Include never observed both magenta content and cyan overlay"
        );
        return false;
    };
    let _saved = write_rgba_png(
        &out_dir.join("screen-include.png"),
        inc.width,
        inc.height,
        &inc.rgba,
    );

    let excluded = match host.screen().capture_with(CaptureOptions {
        display: Some(display_id),
        cursor: false,
        own_windows: OwnWindows::Exclude,
    }) {
        Ok(frame) => frame,
        Err(err) => {
            eprintln!("screen: OwnWindows::Exclude capture failed: {err}");
            return false;
        }
    };
    let _saved = write_rgba_png(
        &out_dir.join("screen-exclude.png"),
        excluded.width,
        excluded.height,
        &excluded.rgba,
    );

    let content_rgb = pixel_at(&excluded, content_pt.0, content_pt.1);
    let overlay_rgb = pixel_at(&excluded, overlay_pt.0, overlay_pt.1);
    let sees_content = content_rgb.is_some_and(is_magenta);
    let hides_overlay = overlay_rgb.is_some_and(|rgb| !is_cyan(rgb));

    let is_kde = cfg!(target_os = "linux")
        && std::env::var("XDG_CURRENT_DESKTOP")
            .unwrap_or_default()
            .to_ascii_lowercase()
            .contains("kde");

    eprintln!(
        "screen: include_pts=({content_pt:?}, {overlay_pt:?}) exclude_content_visible={sees_content} ({content_rgb:?}) exclude_overlay_hidden={hides_overlay} ({overlay_rgb:?}) kde_pid_scoped={is_kde}"
    );
    if is_kde {
        hides_overlay
    } else {
        sees_content && hides_overlay
    }
}

fn find_color(frame: &Frame, pred: fn([u8; 3]) -> bool) -> Option<(u32, u32)> {
    let step = 8u32;
    let mut y = step;
    while y < frame.height {
        let mut x = step;
        while x < frame.width {
            if let Some(rgb) = pixel_at(frame, x, y)
                && pred(rgb)
            {
                return Some((x, y));
            }
            x = x.saturating_add(step);
        }
        y = y.saturating_add(step);
    }
    None
}

fn pixel_at(frame: &Frame, x: u32, y: u32) -> Option<[u8; 3]> {
    let ux = usize::try_from(x).ok()?;
    let uy = usize::try_from(y).ok()?;
    let uw = usize::try_from(frame.width).ok()?;
    let idx = uy.checked_mul(uw)?.checked_add(ux)?.checked_mul(4)?;
    let slice = frame.rgba.get(idx..idx + 3)?;
    Some([*slice.first()?, *slice.get(1)?, *slice.get(2)?])
}

const fn is_magenta([r, g, b]: [u8; 3]) -> bool {
    r > 230 && g < 25 && b > 230
}

const fn is_cyan([r, g, b]: [u8; 3]) -> bool {
    r < 25 && g > 230 && b > 230
}
