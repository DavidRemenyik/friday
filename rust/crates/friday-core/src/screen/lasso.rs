use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

use friday_platform::{DisplayId, Rect};
use serde::{Deserialize, Serialize};

use crate::screen::image_ops::encode_jpeg;
use crate::screen::lasso_mark::mark_rgba;

const RECENT_TTL: Duration = Duration::from_secs(15);

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct LassoPoint {
    pub x: f64,
    pub y: f64,
}

impl LassoPoint {
    pub const fn new(x: f64, y: f64) -> Self {
        Self { x, y }
    }
}

#[derive(Debug, Clone)]
struct RecentLasso {
    path: Vec<LassoPoint>,
    bounds: Rect,
    display_id: DisplayId,
    recorded_at: Instant,
}

#[derive(Debug, Default)]
pub struct LassoState {
    inner: Mutex<LassoInner>,
}

#[derive(Debug, Default)]
struct LassoInner {
    active_path: Vec<LassoPoint>,
    recent: Option<RecentLasso>,
}

impl LassoState {
    pub fn begin(&self, start: LassoPoint) {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard.active_path = vec![start];
        guard.recent = None;
    }

    pub fn add(&self, point: LassoPoint) -> bool {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(last) = guard.active_path.last()
            && (last.x - point.x).hypot(last.y - point.y) < 2.0
        {
            return false;
        }
        guard.active_path.push(point);
        true
    }

    pub fn points(&self) -> Vec<LassoPoint> {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .active_path
            .clone()
    }

    pub fn end(&self) -> Option<Vec<LassoPoint>> {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let drawn = std::mem::take(&mut guard.active_path);
        has_stroke(&drawn).then_some(drawn)
    }

    pub fn remember(&self, path: Vec<LassoPoint>, bounds: Rect, display_id: DisplayId) {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard.recent = Some(RecentLasso {
            path,
            bounds,
            display_id,
            recorded_at: Instant::now(),
        });
    }

    pub fn clear_recent(&self) {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .recent = None;
    }

    pub fn clear(&self) {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard.active_path.clear();
    }

    pub fn mark_if_recent(
        &self,
        rgba: &[u8],
        width: u32,
        height: u32,
        display_id: DisplayId,
        bounds: Rect,
        quality: u8,
    ) -> Option<Vec<u8>> {
        let recent = {
            let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            guard.recent.clone()?
        };
        if recent.display_id != display_id || recent.recorded_at.elapsed() > RECENT_TTL {
            return None;
        }
        let _ = bounds;
        let marked = mark_rgba(rgba, width, height, &recent.path, recent.bounds)?;
        encode_jpeg(&marked, width, height, quality).ok()
    }
}

pub fn has_stroke(path: &[LassoPoint]) -> bool {
    if path.len() < 4 {
        return false;
    }
    let length: f64 = path
        .windows(2)
        .map(|pair| match pair {
            [a, b] => (b.x - a.x).hypot(b.y - a.y),
            _ => 0.0,
        })
        .sum();
    length >= 40.0
}
