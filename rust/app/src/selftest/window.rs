use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant};

use friday_platform::Display;
use tauri::{AppHandle, WebviewWindow};

use super::fixture::Fixture;
use super::geometry::WindowMetrics;
use crate::island::{self, HitRect};

pub(super) fn wait_for_hit_rects(
    window: &WebviewWindow,
    timeout: Duration,
) -> Result<Vec<HitRect>, String> {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        let rects: Vec<HitRect> = island::interactive_rects(window)
            .into_iter()
            .filter(|rect| rect.width > 0 && rect.height > 0)
            .collect();
        if !rects.is_empty() {
            thread::sleep(Duration::from_millis(300));
            let settled: Vec<HitRect> = island::interactive_rects(window)
                .into_iter()
                .filter(|rect| rect.width > 0 && rect.height > 0)
                .collect();
            return Ok(if settled.is_empty() { rects } else { settled });
        }
        thread::sleep(Duration::from_millis(50));
    }
    Err(format!(
        "island did not report any interactive hit rects within {}s",
        timeout.as_secs()
    ))
}

pub(super) fn open_fixture(
    handle: &AppHandle,
    fixture: &Fixture,
    display: &Display,
) -> Result<WebviewWindow, String> {
    let (tx, rx) = mpsc::channel();
    let app = handle.clone();
    let target_fixture = fixture.clone();
    let target_display = display.clone();
    handle
        .run_on_main_thread(move || {
            let _sent = tx.send(target_fixture.open_window(&app, &target_display));
        })
        .map_err(|error| format!("schedule open fixture: {error}"))?;
    rx.recv()
        .map_err(|error| format!("receive fixture window: {error}"))?
}

pub(super) fn open_island(handle: &AppHandle) -> Result<WebviewWindow, String> {
    let (tx, rx) = mpsc::channel();
    let app = handle.clone();
    handle
        .run_on_main_thread(move || {
            let _sent =
                tx.send(island::open(&app).map_err(|error| format!("open island: {error}")));
        })
        .map_err(|error| format!("schedule open island: {error}"))?;
    rx.recv()
        .map_err(|error| format!("receive island window: {error}"))?
}

pub(super) fn read_metrics(
    handle: &AppHandle,
    window: &WebviewWindow,
) -> Result<WindowMetrics, String> {
    let (tx, rx) = mpsc::channel();
    let target = window.clone();
    handle
        .run_on_main_thread(move || {
            let result = (|| {
                let origin = target
                    .outer_position()
                    .map_err(|error| format!("island position: {error}"))?;
                let size = target
                    .inner_size()
                    .map_err(|error| format!("island size: {error}"))?;
                let scale = target
                    .scale_factor()
                    .map_err(|error| format!("island scale: {error}"))?;
                Ok(WindowMetrics {
                    origin,
                    size,
                    scale,
                })
            })();
            let _sent = tx.send(result);
        })
        .map_err(|error| format!("schedule island metrics: {error}"))?;
    rx.recv()
        .map_err(|error| format!("receive island metrics: {error}"))?
}

pub(super) fn close(handle: &AppHandle, window: &WebviewWindow) {
    let (tx, rx) = mpsc::channel();
    let target = window.clone();
    if handle
        .run_on_main_thread(move || {
            let _closed = target.close();
            let _sent = tx.send(());
        })
        .is_ok()
    {
        let _done = rx.recv_timeout(Duration::from_secs(2));
    }
}

pub(super) fn wait_until(timeout: Duration, mut predicate: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        if predicate() {
            return true;
        }
        thread::sleep(Duration::from_millis(25));
    }
    predicate()
}
