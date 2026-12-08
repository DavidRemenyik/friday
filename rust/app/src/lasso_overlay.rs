use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use friday_core::screen::LassoPoint;
use friday_platform::Display;
use serde::Serialize;
use tauri::{AppHandle, Emitter, Listener, Manager};
use tokio::sync::Notify;

use crate::overlay_window::{OverlaySpec, close_on_main, open_overlay_window};

pub(crate) const LASSO_LABEL: &str = "lasso";
pub(crate) const LASSO_NAMESPACE: &str = "friday-lasso";

#[derive(Debug, Clone, Serialize)]
struct LassoBounds {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct LassoPointsPayload<'a> {
    points: &'a [LassoPoint],
    bounds: LassoBounds,
    ink_hex: &'a str,
}

pub(crate) struct LassoOverlayWindow {
    app: AppHandle,
    display: Display,
    ready: Arc<AtomicBool>,
    ready_notify: Arc<Notify>,
    listener_id: Option<tauri::EventId>,
}

impl std::fmt::Debug for LassoOverlayWindow {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LassoOverlayWindow")
            .field("ready", &self.ready.load(Ordering::Acquire))
            .finish_non_exhaustive()
    }
}

impl Drop for LassoOverlayWindow {
    fn drop(&mut self) {
        if let Some(id) = self.listener_id.take() {
            self.app.unlisten(id);
        }
    }
}

impl LassoOverlayWindow {
    pub(crate) fn open(app: AppHandle, display: Display) -> Result<Self, String> {
        let ready = Arc::new(AtomicBool::new(false));
        let ready_notify = Arc::new(Notify::new());
        let r_flag = Arc::clone(&ready);
        let r_notify = Arc::clone(&ready_notify);
        let listener_id = app.listen("lasso-ready", move |_| {
            r_flag.store(true, Ordering::Release);
            r_notify.notify_waiters();
        });

        open_overlay_window(
            &app,
            &OverlaySpec {
                label: LASSO_LABEL.to_owned(),
                title: "Friday Lasso".to_owned(),
                url: "index.html?view=lasso".to_owned(),
                namespace: LASSO_NAMESPACE.to_owned(),
                display: display.clone(),
            },
        )?;

        Ok(Self {
            app,
            display,
            ready,
            ready_notify,
            listener_id: Some(listener_id),
        })
    }

    pub(crate) async fn wait_ready(&self, timeout: Duration) -> bool {
        if self.ready.load(Ordering::Acquire) {
            return true;
        }
        let deadline = Instant::now() + timeout;
        while !self.ready.load(Ordering::Acquire) {
            let Some(remaining) = deadline.checked_duration_since(Instant::now()) else {
                return false;
            };
            let _notified = tokio::time::timeout(remaining, self.ready_notify.notified()).await;
        }
        true
    }

    pub(crate) fn draw(&self, points: &[LassoPoint], ink_hex: &str) {
        let payload = LassoPointsPayload {
            points,
            bounds: LassoBounds {
                x: self.display.bounds.x,
                y: self.display.bounds.y,
                width: self.display.bounds.width,
                height: self.display.bounds.height,
            },
            ink_hex,
        };
        let _sent = self.app.emit_to(LASSO_LABEL, "lasso-points", payload);
    }

    pub(crate) fn clear(&self) {
        let _sent = self.app.emit_to(LASSO_LABEL, "lasso-clear", ());
    }

    pub(crate) fn close(&self) {
        if let Some(win) = self.app.get_webview_window(LASSO_LABEL) {
            close_on_main(&self.app, &win);
        }
    }
}
