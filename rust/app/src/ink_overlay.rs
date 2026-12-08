use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use friday_core::agent::AgentFuture;
use friday_core::log::Log;
use friday_core::screen::{InkSessionConfig, InkSink, encode_png};
use friday_platform::{CaptureOptions, Display, OwnWindows, Screen};
use tauri::{AppHandle, Emitter, Listener, Manager};
use tokio::sync::Notify;

use crate::ink_events::{BeginPayload, BrightnessPayload, DoneEvent, LinesEvent, LogEvent};
use crate::overlay_window::{OverlaySpec, close_on_main, open_overlay_window};

pub(crate) const INK_LABEL: &str = "ink";
pub(crate) const INK_NAMESPACE: &str = "friday-ink";

pub(crate) struct TauriInkSink {
    app: AppHandle,
    screen: Arc<dyn Screen>,
    display: Display,
    ready: Arc<AtomicBool>,
    ready_notify: Arc<Notify>,
    lines: Arc<Mutex<Vec<String>>>,
    lines_notify: Arc<Notify>,
    done: Arc<Mutex<Option<Vec<String>>>>,
    done_notify: Arc<Notify>,
    listener_ids: Vec<tauri::EventId>,
}

impl std::fmt::Debug for TauriInkSink {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("TauriInkSink")
            .field("ready", &self.ready.load(Ordering::Acquire))
            .finish_non_exhaustive()
    }
}

impl Drop for TauriInkSink {
    fn drop(&mut self) {
        for id in self.listener_ids.drain(..) {
            self.app.unlisten(id);
        }
    }
}

impl TauriInkSink {
    pub(crate) fn open(
        app: AppHandle,
        screen: Arc<dyn Screen>,
        display: Display,
    ) -> Result<Self, String> {
        let ready = Arc::new(AtomicBool::new(false));
        let ready_notify = Arc::new(Notify::new());
        let lines = Arc::new(Mutex::new(Vec::new()));
        let lines_notify = Arc::new(Notify::new());
        let done = Arc::new(Mutex::new(None));
        let done_notify = Arc::new(Notify::new());

        let r_flag = Arc::clone(&ready);
        let r_notify = Arc::clone(&ready_notify);
        let id_ready = app.listen("ink-ready", move |_| {
            r_flag.store(true, Ordering::Release);
            r_notify.notify_waiters();
        });

        let l_store = Arc::clone(&lines);
        let l_notify = Arc::clone(&lines_notify);
        let id_lines = app.listen("ink-lines", move |event| {
            if let Ok(parsed) = serde_json::from_str::<LinesEvent>(event.payload()) {
                l_store
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .extend(parsed.lines);
                l_notify.notify_waiters();
            }
        });

        let d_store = Arc::clone(&done);
        let d_notify = Arc::clone(&done_notify);
        let id_done = app.listen("ink-done", move |event| {
            if let Ok(parsed) = serde_json::from_str::<DoneEvent>(event.payload()) {
                *d_store.lock().unwrap_or_else(PoisonError::into_inner) = Some(parsed.errors);
                d_notify.notify_waiters();
            }
        });

        let id_log = app.listen("ink-log", move |event| {
            if let Ok(parsed) = serde_json::from_str::<LogEvent>(event.payload()) {
                Log::write(&format!("ink: {}", parsed.text));
            }
        });

        open_overlay_window(
            &app,
            &OverlaySpec {
                label: INK_LABEL.to_owned(),
                title: "Friday Ink".to_owned(),
                url: "index.html?view=ink".to_owned(),
                namespace: INK_NAMESPACE.to_owned(),
                display: display.clone(),
            },
        )?;

        Ok(Self {
            app,
            screen,
            display,
            ready,
            ready_notify,
            lines,
            lines_notify,
            done,
            done_notify,
            listener_ids: vec![id_ready, id_lines, id_done, id_log],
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

    pub(crate) fn close_window(&self) {
        if let Some(win) = self.app.get_webview_window(INK_LABEL) {
            close_on_main(&self.app, &win);
        }
    }
}

impl InkSink for TauriInkSink {
    fn is_available(&self) -> bool {
        true
    }

    fn begin(&self, config: InkSessionConfig) -> bool {
        self.lines
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clear();
        *self.done.lock().unwrap_or_else(PoisonError::into_inner) = None;
        let payload = BeginPayload {
            w: config.canvas_width,
            h: config.canvas_height,
            ink: config.ink_hex,
            spoken: config.spoken,
            brightness: config
                .brightness
                .map(|(cols, rows, values)| BrightnessPayload { cols, rows, values }),
        };
        self.app.emit_to(INK_LABEL, "ink-begin", payload).is_ok()
    }

    fn feed(&self, program: &str, done: bool) {
        let _sent = self.app.emit_to(
            INK_LABEL,
            "ink-feed",
            serde_json::json!({ "code": program, "done": done }),
        );
    }

    fn line_start(&self, index: usize) {
        let _sent = self.app.emit_to(
            INK_LABEL,
            "ink-line-start",
            serde_json::json!({ "index": index }),
        );
    }

    fn line_end(&self, index: usize) {
        let _sent = self.app.emit_to(
            INK_LABEL,
            "ink-line-end",
            serde_json::json!({ "index": index }),
        );
    }

    fn finish(&self) {
        let _sent = self.app.emit_to(INK_LABEL, "ink-finish", ());
    }

    fn clear(&self) {
        let _sent = self.app.emit_to(INK_LABEL, "ink-clear", ());
    }

    fn wait_lines(&self, timeout: Duration) -> AgentFuture<'_, Vec<String>> {
        Box::pin(async move {
            let deadline = Instant::now() + timeout;
            loop {
                {
                    let current = self.lines.lock().unwrap_or_else(PoisonError::into_inner);
                    if !current.is_empty() {
                        return current.clone();
                    }
                }
                let Some(remaining) = deadline.checked_duration_since(Instant::now()) else {
                    return self
                        .lines
                        .lock()
                        .unwrap_or_else(PoisonError::into_inner)
                        .clone();
                };
                let _notified = tokio::time::timeout(remaining, self.lines_notify.notified()).await;
            }
        })
    }

    fn wait_done(&self, timeout: Duration) -> AgentFuture<'_, Option<Vec<String>>> {
        Box::pin(async move {
            let deadline = Instant::now() + timeout;
            loop {
                {
                    let current = self.done.lock().unwrap_or_else(PoisonError::into_inner);
                    if let Some(errors) = current.as_ref() {
                        return Some(errors.clone());
                    }
                }
                let Some(remaining) = deadline.checked_duration_since(Instant::now()) else {
                    return self
                        .done
                        .lock()
                        .unwrap_or_else(PoisonError::into_inner)
                        .clone();
                };
                let _notified = tokio::time::timeout(remaining, self.done_notify.notified()).await;
            }
        })
    }

    fn snapshot(&self, path: &Path) -> AgentFuture<'_, bool> {
        let path = path.to_path_buf();
        let screen = Arc::clone(&self.screen);
        let display_id = self.display.id;
        Box::pin(async move {
            tokio::task::spawn_blocking(move || {
                capture_snapshot_blocking(&*screen, display_id, &path)
            })
            .await
            .unwrap_or(false)
        })
    }
}

fn capture_snapshot_blocking(
    screen: &dyn Screen,
    display_id: friday_platform::DisplayId,
    path: &Path,
) -> bool {
    let Ok(frame) = screen.capture_with(CaptureOptions {
        display: Some(display_id),
        cursor: false,
        own_windows: OwnWindows::Include,
    }) else {
        return false;
    };
    let Ok(png) = encode_png(&frame.rgba, frame.width, frame.height) else {
        return false;
    };
    if let Some(parent) = path.parent() {
        let _created = std::fs::create_dir_all(parent);
    }
    std::fs::write(path, png).is_ok()
}
