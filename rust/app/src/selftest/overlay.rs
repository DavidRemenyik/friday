use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use friday_platform::{
    Action, Button, CaptureRequest, Display, DisplayId, Frame, GridPoint, Screen,
};
use tauri::{AppHandle, Listener, RunEvent};

use super::fixture::{FIXTURE_RGB, FIXTURE_SCHEME, Fixture};
use super::geometry::{SamplePoints, compute_sample_points, is_fixture_color, sample_rgb, to_grid};
use super::window;
use crate::island;
use crate::platform::Host;

const POINTER_SETTLE: Duration = Duration::from_millis(120);
const CLICK_TIMEOUT: Duration = Duration::from_millis(1500);
const CAPTURE_TIMEOUT: Duration = Duration::from_secs(3);

pub(crate) fn run() -> bool {
    let passed = Arc::new(AtomicBool::new(false));
    let worker_passed = Arc::clone(&passed);
    let fixture = Fixture::new();
    let protocol_fixture = fixture.clone();

    let island_presses = Arc::new(AtomicUsize::new(0));
    let listener_presses = Arc::clone(&island_presses);
    let builder = tauri::Builder::default()
        .register_uri_scheme_protocol(FIXTURE_SCHEME, move |_ctx, request| {
            protocol_fixture.handle_request(&request)
        })
        .invoke_handler(tauri::generate_handler![island::set_interactive])
        .setup(move |app| {
            app.listen("island-pressed", move |_| {
                listener_presses.fetch_add(1, Ordering::AcqRel);
            });
            Ok(())
        });

    let app = match builder.build(tauri::generate_context!()) {
        Ok(app) => app,
        Err(error) => {
            eprintln!("overlay: tauri build failed: {error}");
            return false;
        }
    };
    let started = AtomicBool::new(false);
    let _exit_code = app.run_return(move |handle, event| {
        if matches!(event, RunEvent::Ready) && !started.swap(true, Ordering::AcqRel) {
            let worker_handle = handle.clone();
            let result_flag = Arc::clone(&worker_passed);
            let worker_fixture = fixture.clone();
            let worker_presses = Arc::clone(&island_presses);
            thread::spawn(move || {
                let ok = run_worker(
                    &worker_handle,
                    &worker_fixture,
                    &worker_presses,
                    &result_flag,
                );
                worker_handle.exit(i32::from(!ok));
            });
        }
    });
    passed.load(Ordering::Acquire)
}

fn run_worker(
    handle: &AppHandle,
    fixture: &Fixture,
    island_presses: &AtomicUsize,
    result_flag: &AtomicBool,
) -> bool {
    let host = match Host::connect() {
        Ok(host) => host,
        Err(error) => {
            eprintln!("overlay: platform unavailable: {error}");
            return false;
        }
    };
    let displays = match host.screen().displays() {
        Ok(displays) => displays,
        Err(error) => {
            eprintln!("overlay: enumerate displays: {error}");
            return false;
        }
    };
    let Some(primary) = displays.first().cloned() else {
        eprintln!("overlay: no displays returned by platform");
        return false;
    };
    let fixture_window = match window::open_fixture(handle, fixture, &primary) {
        Ok(window) => window,
        Err(error) => {
            eprintln!("overlay: {error}");
            return false;
        }
    };

    let ok = match verify(handle, &host, fixture, &displays, island_presses) {
        Ok(()) => true,
        Err(reason) => {
            eprintln!("overlay: {reason}");
            false
        }
    };
    result_flag.store(ok, Ordering::Release);
    window::close(handle, &fixture_window);
    ok
}

fn verify(
    handle: &AppHandle,
    host: &Host,
    fixture: &Fixture,
    displays: &[Display],
    island_presses: &AtomicUsize,
) -> Result<(), String> {
    if !fixture.wait_ready(Duration::from_secs(20)) {
        return Err(format!(
            "fixture window did not report ready within 20s ({})",
            fixture.diagnostics()
        ));
    }
    thread::sleep(Duration::from_millis(250));

    let island_window = window::open_island(handle)?;
    let rects = window::wait_for_hit_rects(&island_window, Duration::from_secs(20))?;
    let metrics = window::read_metrics(handle, &island_window)?;
    let points = compute_sample_points(displays, &metrics, &rects)?;

    move_neutral(host, points.display.id)?;

    verify_pixels_visible(host.screen(), &points)?;
    verify_inside_click(host, &points, fixture, island_presses)?;
    verify_outside_click(host, &points, fixture, island_presses)?;

    window::close(handle, &island_window);
    verify_pixels_cleared(host.screen(), &points)?;
    Ok(())
}

fn verify_pixels_visible(screen: &dyn Screen, points: &SamplePoints) -> Result<(), String> {
    let deadline = Instant::now() + CAPTURE_TIMEOUT;
    let mut last = None;
    while Instant::now() < deadline {
        let frame = capture_display(screen, points.display.id)?;
        let inside_rgb = sample_rgb(&frame, points.inside)?;
        let outside_rgb = sample_rgb(&frame, points.outside)?;
        if !is_fixture_color(inside_rgb) && is_fixture_color(outside_rgb) {
            return Ok(());
        }
        last = Some((inside_rgb, outside_rgb));
        thread::sleep(Duration::from_millis(150));
    }
    Err(match last {
        Some((inside, outside)) => format!(
            "pixel check failed: inside={inside:?} (expected non-fixture), outside={outside:?} (expected {FIXTURE_RGB:?})"
        ),
        None => "pixel check timed out without a frame".to_owned(),
    })
}

fn verify_inside_click(
    host: &Host,
    points: &SamplePoints,
    fixture: &Fixture,
    island_presses: &AtomicUsize,
) -> Result<(), String> {
    let target = to_grid(points.inside)?;
    let presses_before = island_presses.load(Ordering::Acquire);
    let fixture_before = fixture.clicks();

    click_point(host, points.display.id, target)?;
    let pressed = window::wait_until(CLICK_TIMEOUT, || {
        island_presses.load(Ordering::Acquire) > presses_before
    });
    thread::sleep(Duration::from_millis(150));
    let fixture_after = fixture.clicks();
    if !pressed {
        return Err(format!(
            "check (c) failed: click inside hit rect did not emit island-pressed (fixture clicks {fixture_before} -> {fixture_after})"
        ));
    }
    if fixture_after != fixture_before {
        return Err(format!(
            "check (c) failed: click inside hit rect leaked to fixture ({fixture_before} -> {fixture_after})"
        ));
    }
    Ok(())
}

fn verify_outside_click(
    host: &Host,
    points: &SamplePoints,
    fixture: &Fixture,
    island_presses: &AtomicUsize,
) -> Result<(), String> {
    let target = to_grid(points.outside)?;
    let presses_before = island_presses.load(Ordering::Acquire);
    let fixture_before = fixture.clicks();

    click_point(host, points.display.id, target)?;
    let reached_fixture = window::wait_until(CLICK_TIMEOUT, || fixture.clicks() > fixture_before);
    thread::sleep(Duration::from_millis(150));
    let presses_after = island_presses.load(Ordering::Acquire);
    if !reached_fixture {
        return Err(format!(
            "check (d) failed: click outside hit rects did not reach fixture (island presses {presses_before} -> {presses_after})"
        ));
    }
    if presses_after != presses_before {
        return Err(format!(
            "check (d) failed: click outside hit rects triggered island-pressed ({presses_before} -> {presses_after})"
        ));
    }
    Ok(())
}

fn verify_pixels_cleared(screen: &dyn Screen, points: &SamplePoints) -> Result<(), String> {
    let deadline = Instant::now() + CAPTURE_TIMEOUT;
    let mut last = None;
    while Instant::now() < deadline {
        let frame = capture_display(screen, points.display.id)?;
        let rgb = sample_rgb(&frame, points.inside)?;
        if is_fixture_color(rgb) {
            return Ok(());
        }
        last = Some(rgb);
        thread::sleep(Duration::from_millis(150));
    }
    Err(format!(
        "check (e) failed: pixel after island close was {last:?}, expected fixture {FIXTURE_RGB:?}"
    ))
}

fn click_point(host: &Host, display: DisplayId, at: GridPoint) -> Result<(), String> {
    #[cfg(not(target_os = "linux"))]
    {
        host.input()
            .act(&Action::Move { to: at }, display)
            .map_err(|error| format!("move pointer: {error}"))?;
        thread::sleep(POINTER_SETTLE);
    }
    host.input()
        .act(
            &Action::Click {
                at,
                button: Button::Left,
                count: 1,
            },
            display,
        )
        .map_err(|error| format!("click pointer: {error}"))
}

fn move_neutral(host: &Host, display: DisplayId) -> Result<(), String> {
    let neutral = GridPoint::new(50.0, 950.0).ok_or_else(|| "invalid neutral point".to_owned())?;
    host.input()
        .act(&Action::Move { to: neutral }, display)
        .map_err(|error| format!("move pointer to neutral corner: {error}"))?;
    thread::sleep(POINTER_SETTLE);
    Ok(())
}

fn capture_display(screen: &dyn Screen, display: DisplayId) -> Result<Frame, String> {
    screen
        .capture(CaptureRequest {
            display: Some(display),
            cursor: false,
        })
        .map_err(|error| format!("capture display: {error}"))
}
