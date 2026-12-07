use std::collections::HashMap;
use std::sync::{Mutex, PoisonError};
use std::time::Duration;

use tauri::{Manager, PhysicalPosition, WebviewWindow};

use super::HitRect;

const POLL: Duration = Duration::from_millis(33);

#[derive(Default)]
struct Hits(Mutex<HashMap<String, Vec<HitRect>>>);

/// Windows cannot give a window a clickable shape, so the whole window lets
/// clicks through and is switched back on while the pointer is over a `HitRect`.
pub(super) fn place(window: &WebviewWindow) -> tauri::Result<()> {
    window.manage(Hits::default());
    if let Some(monitor) = window.primary_monitor()? {
        let free = f64::from(monitor.size().width) - f64::from(window.outer_size()?.width);
        let x = f64::from(monitor.position().x) + free / 2.0;
        window.set_position(PhysicalPosition::new(x, f64::from(monitor.position().y)))?;
    }
    window.set_ignore_cursor_events(true)?;
    let watched = window.clone();
    std::thread::spawn(move || {
        let mut over = false;
        while let Ok(now) = pointer_over(&watched) {
            if now != over {
                if let Err(error) = watched.set_ignore_cursor_events(!now) {
                    eprintln!("island: {error}");
                    break;
                }
                over = now;
            }
            std::thread::sleep(POLL);
        }
    });
    Ok(())
}

#[expect(
    clippy::unnecessary_wraps,
    reason = "same signature as the Linux island, whose call can fail"
)]
pub(super) fn set_interactive(window: &WebviewWindow, rects: Vec<HitRect>) -> tauri::Result<()> {
    let hits = window.state::<Hits>();
    hits.0
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .insert(window.label().to_owned(), rects);
    Ok(())
}

fn pointer_over(window: &WebviewWindow) -> tauri::Result<bool> {
    let pointer = window.cursor_position()?;
    let origin = window.outer_position()?;
    let scale = window.scale_factor()?;
    let x = (pointer.x - f64::from(origin.x)) / scale;
    let y = (pointer.y - f64::from(origin.y)) / scale;
    let hits = window.state::<Hits>();
    let hits = hits.0.lock().unwrap_or_else(PoisonError::into_inner);
    Ok(hits
        .get(window.label())
        .is_some_and(|rects| rects.iter().any(|rect| rect.contains(x, y))))
}

impl HitRect {
    fn contains(self, x: f64, y: f64) -> bool {
        let (left, top) = (f64::from(self.x), f64::from(self.y));
        x >= left
            && y >= top
            && x < left + f64::from(self.width)
            && y < top + f64::from(self.height)
    }
}
