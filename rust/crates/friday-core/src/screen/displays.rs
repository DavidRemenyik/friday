use std::fs;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use friday_platform::{CaptureOptions, DisplayId, Frame, OwnWindows, Screen};
use serde_json::{Value, json};

use crate::FridayError;
use crate::agent::{AgentFuture, ScreenCapture};
use crate::env::Env;
use crate::input_tools::ScreenTarget;
use crate::screen::display_layout::{DisplayInfo, describe_displays, no_screen_error};
use crate::screen::image_ops::{encode_jpeg, fraction_changed, resize_rgba, thumbnail_gray};
use crate::screen::lasso::LassoState;

#[derive(Debug, Clone, Copy)]
struct PinnedDisplay {
    display: DisplayId,
    pointer_display: DisplayId,
}

pub struct ScreenService {
    platform: Arc<dyn Screen>,
    pinned: Mutex<Option<PinnedDisplay>>,
    last_captured: Arc<Mutex<Option<ScreenTarget>>>,
    lasso: Arc<LassoState>,
}

impl std::fmt::Debug for ScreenService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ScreenService").finish_non_exhaustive()
    }
}

impl ScreenService {
    pub fn new(platform: Arc<dyn Screen>, lasso: Arc<LassoState>) -> Self {
        Self {
            platform,
            pinned: Mutex::new(None),
            last_captured: Arc::new(Mutex::new(None)),
            lasso,
        }
    }

    pub fn latest_target(&self) -> Option<ScreenTarget> {
        (*self
            .last_captured
            .lock()
            .unwrap_or_else(PoisonError::into_inner))
        .or_else(|| {
            self.shown_display().ok().map(|d| ScreenTarget {
                display: d.id,
                number: d.number,
                bounds: d.bounds,
            })
        })
    }

    fn record_capture(&self, frame: &Frame) {
        let number = self.number_at(frame.bounds.x, frame.bounds.y).unwrap_or(1);
        *self
            .last_captured
            .lock()
            .unwrap_or_else(PoisonError::into_inner) = Some(ScreenTarget {
            display: frame.display,
            number,
            bounds: frame.bounds,
        });
    }

    pub fn displays(&self) -> Result<Vec<DisplayInfo>, FridayError> {
        let raw = self
            .platform
            .displays()
            .map_err(|err| FridayError::new(err.to_string()))?;
        Ok(describe_displays(&raw))
    }

    pub fn display_at(&self, x: f64, y: f64) -> Result<Option<DisplayInfo>, FridayError> {
        let list = self.displays()?;
        Ok(list
            .iter()
            .find(|d| {
                x >= d.bounds.x
                    && x < d.bounds.x + d.bounds.width
                    && y >= d.bounds.y
                    && y < d.bounds.y + d.bounds.height
            })
            .cloned()
            .or_else(|| list.into_iter().next()))
    }

    pub fn number_at(&self, x: f64, y: f64) -> Option<usize> {
        self.display_at(x, y).ok().flatten().map(|d| d.number)
    }

    pub fn shown_display(&self) -> Result<DisplayInfo, FridayError> {
        let list = self.displays()?;
        let fallback = list
            .first()
            .cloned()
            .ok_or_else(|| FridayError::new("No display available for capture"))?;
        let pointer = self
            .platform
            .pointer_display()
            .ok()
            .flatten()
            .unwrap_or(fallback.id);
        let mut pinned = self.pinned.lock().unwrap_or_else(PoisonError::into_inner);
        let target = if let Some(pin) = *pinned {
            if pin.pointer_display == pointer {
                pin.display
            } else {
                *pinned = None;
                pointer
            }
        } else {
            pointer
        };
        Ok(list
            .into_iter()
            .find(|d| d.id == target)
            .unwrap_or(fallback))
    }

    pub fn shown_number(&self) -> usize {
        self.shown_display().map_or(1, |d| d.number)
    }

    pub fn show(&self, number: i32) -> Value {
        let Ok(list) = self.displays() else {
            return json!({ "error": "Could not enumerate displays." });
        };
        let pointer = self
            .platform
            .pointer_display()
            .ok()
            .flatten()
            .or_else(|| list.first().map(|d| d.id));
        let mut pinned = self.pinned.lock().unwrap_or_else(PoisonError::into_inner);
        if number == 0 {
            *pinned = None;
            return json!({ "ok": true, "showing": "the screen with the pointer" });
        }
        let Ok(target_num) = usize::try_from(number) else {
            return no_screen_error(number, &list);
        };
        let Some(display) = list.iter().find(|d| d.number == target_num) else {
            return no_screen_error(number, &list);
        };
        if let Some(pointer_display) = pointer {
            *pinned = Some(PinnedDisplay {
                display: display.id,
                pointer_display,
            });
        }
        json!({
            "ok": true,
            "showing": display.summary,
            "note": "The next screen image shows it. It switches back to following the pointer when the pointer moves to another screen."
        })
    }

    pub fn capture_frame(
        &self,
        display: Option<DisplayId>,
        cursor: bool,
        own_windows: OwnWindows,
    ) -> Result<Frame, FridayError> {
        let target = match display {
            Some(id) => Some(id),
            None => self.shown_display().ok().map(|d| d.id),
        };
        let frame = self
            .platform
            .capture_with(CaptureOptions {
                display: target,
                cursor,
                own_windows,
            })
            .map_err(|err| FridayError::new(err.to_string()))?;
        self.record_capture(&frame);
        Ok(frame)
    }

    pub fn capture_jpeg(
        &self,
        max_width: u32,
        quality: u8,
        display: Option<DisplayId>,
        own_windows: OwnWindows,
    ) -> Result<Vec<u8>, FridayError> {
        if let Some(file) = Env::screen()
            && let Ok(bytes) = fs::read(&file)
        {
            return Ok(bytes);
        }
        let frame = self.capture_frame(display, true, own_windows)?;
        let (w, h, rgba) = resize_rgba(&frame.rgba, frame.width, frame.height, max_width);
        if let Some(marked) =
            self.lasso
                .mark_if_recent(&rgba, w, h, frame.display, frame.bounds, quality)
        {
            return Ok(marked);
        }
        encode_jpeg(&rgba, w, h, quality)
    }

    pub async fn settle(&self, limit: Duration) {
        let started = Instant::now();
        let mut previous: Option<Vec<u8>> = None;
        tokio::time::sleep(Duration::from_millis(150)).await;
        while started.elapsed() < limit {
            let platform = Arc::clone(&self.platform);
            let target = self.shown_display().ok().map(|d| d.id);
            let shot = tokio::task::spawn_blocking(move || {
                platform.capture_with(CaptureOptions {
                    display: target,
                    cursor: false,
                    own_windows: OwnWindows::Exclude,
                })
            })
            .await;
            let Ok(Ok(frame)) = shot else {
                return;
            };
            let pixels = thumbnail_gray(&frame.rgba, frame.width, frame.height, 240);
            if let Some(prev) = &previous
                && fraction_changed(prev, &pixels) < 0.002
            {
                return;
            }
            previous = Some(pixels);
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }

    pub fn lasso(&self) -> &Arc<LassoState> {
        &self.lasso
    }
}

impl ScreenCapture for ScreenService {
    fn capture(&self, max_width: u32, quality: f32) -> AgentFuture<'_, Option<Vec<u8>>> {
        #[expect(
            clippy::cast_possible_truncation,
            reason = "clamped quality 5.0..=100.0 fits in i32"
        )]
        let q = u8::try_from((quality.clamp(0.05, 1.0) * 100.0).round() as i32).unwrap_or(60);
        Box::pin(async move {
            let platform = Arc::clone(&self.platform);
            let lasso = Arc::clone(&self.lasso);
            let last_captured = Arc::clone(&self.last_captured);
            let shown = self.shown_display().ok();
            let target = shown.as_ref().map(|d| d.id);
            let shown_number = shown.as_ref().map_or(1, |d| d.number);
            tokio::task::spawn_blocking(move || {
                if let Some(file) = Env::screen()
                    && let Ok(bytes) = fs::read(&file)
                {
                    return Some(bytes);
                }
                let frame = platform
                    .capture_with(CaptureOptions {
                        display: target,
                        cursor: true,
                        own_windows: OwnWindows::Exclude,
                    })
                    .ok()?;
                *last_captured.lock().unwrap_or_else(PoisonError::into_inner) =
                    Some(ScreenTarget {
                        display: frame.display,
                        number: shown_number,
                        bounds: frame.bounds,
                    });
                let (w, h, rgba) = resize_rgba(&frame.rgba, frame.width, frame.height, max_width);
                if let Some(marked) =
                    lasso.mark_if_recent(&rgba, w, h, frame.display, frame.bounds, q)
                {
                    return Some(marked);
                }
                encode_jpeg(&rgba, w, h, q).ok()
            })
            .await
            .ok()
            .flatten()
        })
    }

    fn latest_screen(&self) -> Option<ScreenTarget> {
        self.latest_target()
    }
}
