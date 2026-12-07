use crate::cli::{CliOptions, ExitCode, QaState};
use crate::face::{FaceBrain, Point2D};
use crate::render::render_frame;
use crate::text::FontSet;
use crate::ui_state::{CLOSE_BUTTON_RECT, FocusTarget, PRIMARY_BUTTON_RECT, UiModel, UiPhase};
use crate::win::{install, layered, process, registry};
use std::path::PathBuf;
use std::sync::mpsc::{self, Receiver};
use std::thread;
use std::time::Instant;
use tiny_skia::Pixmap;
use windows::Win32::Foundation::{HWND, LPARAM, POINT, WPARAM};
use windows::Win32::Graphics::Gdi::ScreenToClient;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    ReleaseCapture, VK_ESCAPE, VK_RETURN, VK_SPACE, VK_TAB,
};
use windows::Win32::UI::WindowsAndMessaging::{
    DestroyWindow, GetCursorPos, HTCAPTION, SendMessageW, WM_NCLBUTTONDOWN,
};

enum WorkerEvent {
    Progress(f32, String),
    Done(PathBuf),
    Failed(String, ExitCode),
}

pub(crate) struct AppWindow {
    hwnd: HWND,
    pub scale: f32,
    started: Instant,
    finished_at: Option<Instant>,
    launch_path: Option<PathBuf>,
    pub ui: UiModel,
    brain: FaceBrain,
    fonts: FontSet,
    pixmap: Pixmap,
    opts: CliOptions,
    worker_rx: Option<Receiver<WorkerEvent>>,
    pub exit_code: ExitCode,
}

impl AppWindow {
    pub(crate) fn new(hwnd: HWND, scale: f32, pixmap: Pixmap, opts: CliOptions) -> Self {
        let is_upgrade = registry::installed_version().is_some();
        let reduced_motion = layered::is_reduced_motion();
        let qa_state = opts.qa_state;
        Self {
            hwnd,
            scale,
            started: Instant::now(),
            finished_at: None,
            launch_path: None,
            ui: UiModel::new(is_upgrade, reduced_motion, qa_state),
            brain: FaceBrain::new(),
            fonts: FontSet::load_system(),
            pixmap,
            opts,
            worker_rx: None,
            exit_code: ExitCode::Cancelled,
        }
    }

    pub(crate) fn tick(&mut self) {
        let elapsed = self.started.elapsed().as_secs_f32();
        if !self.ui.qa_locked && matches!(self.ui.phase, UiPhase::Waking) && elapsed >= 0.70 {
            let is_upgrade = registry::installed_version().is_some();
            self.ui.phase = UiPhase::Idle { is_upgrade };
        }

        self.poll_worker();

        if let Some(done_at) = self.finished_at
            && !self.ui.qa_locked
            && done_at.elapsed().as_secs_f32() >= 1.1
        {
            if self.opts.should_launch_after_install()
                && let Some(exe) = self.launch_path.take()
                && let Err(err) = process::launch_friday(&exe)
            {
                eprintln!("launch Friday: {err}");
            }
            self.exit_code = ExitCode::Success;
            // SAFETY: `self.hwnd` is owned by this thread's message loop.
            if let Err(err) = unsafe { DestroyWindow(self.hwnd) } {
                eprintln!("DestroyWindow: {err}");
            }
            return;
        }

        self.update_cursor_from_screen();
        self.paint_now();
    }

    fn poll_worker(&mut self) {
        let mut events = Vec::new();
        if let Some(rx) = &self.worker_rx {
            while let Ok(ev) = rx.try_recv() {
                events.push(ev);
            }
        }
        for ev in events {
            match ev {
                WorkerEvent::Progress(progress, status) => {
                    self.ui.phase = UiPhase::Installing { progress, status };
                }
                WorkerEvent::Done(app_exe) => {
                    self.ui.phase = UiPhase::Finished {
                        status: String::from("Friday is ready"),
                    };
                    self.launch_path = Some(app_exe);
                    self.finished_at = Some(Instant::now());
                    self.worker_rx = None;
                }
                WorkerEvent::Failed(reason, code) => {
                    self.ui.phase = UiPhase::Failed { reason };
                    self.ui.focus = FocusTarget::Primary;
                    self.exit_code = code;
                    self.worker_rx = None;
                }
            }
        }
    }

    fn start_install(&mut self) {
        if self.ui.qa_locked || self.worker_rx.is_some() {
            return;
        }
        let (tx, rx) = mpsc::channel();
        self.worker_rx = Some(rx);
        self.ui.phase = UiPhase::Installing {
            progress: 0.04,
            status: String::from("Starting setup..."),
        };
        let force_missing = self.opts.qa_force_webview2_missing;
        thread::spawn(move || {
            let res = install::run_install(force_missing, |p, msg| {
                if tx.send(WorkerEvent::Progress(p, msg.to_owned())).is_err() {
                    eprintln!("progress receiver closed");
                }
            });
            match res {
                Ok(report) => {
                    if tx.send(WorkerEvent::Done(report.app_exe)).is_err() {
                        eprintln!("completion receiver closed");
                    }
                }
                Err(err) => {
                    let code = err.exit_code();
                    if tx.send(WorkerEvent::Failed(err.to_string(), code)).is_err() {
                        eprintln!("failure receiver closed");
                    }
                }
            }
        });
    }

    fn update_cursor_from_screen(&mut self) {
        let mut pt = POINT::default();
        // SAFETY: `pt` is a valid writable `POINT`.
        if unsafe { GetCursorPos(&raw mut pt) }.is_ok() {
            // SAFETY: `self.hwnd` and `pt` are valid.
            if unsafe { ScreenToClient(self.hwnd, &raw mut pt) }.as_bool() {
                let logical = Point2D::new(
                    f32::from(i16::try_from(pt.x).unwrap_or(0)) / self.scale,
                    f32::from(i16::try_from(pt.y).unwrap_or(0)) / self.scale,
                );
                self.ui.update_pointer(logical);
            }
        }
    }

    pub(crate) fn paint_now(&mut self) {
        let t = match self.opts.qa_state {
            Some(QaState::Waking) => 0.12,
            Some(_) => 1.5,
            None => self.started.elapsed().as_secs_f32(),
        };
        let reduced = self.ui.reduced_motion || self.opts.qa_state.is_some();
        let pose = self
            .brain
            .step(t, self.ui.face_state(), self.ui.cursor_norm, reduced);
        render_frame(&mut self.pixmap, &self.fonts, &self.ui, &pose, self.scale);
        if let Err(err) = layered::present_pixmap(self.hwnd, &self.pixmap) {
            eprintln!("present_pixmap: {err}");
        }
    }

    pub(crate) fn on_left_click(&mut self, logical: Point2D) {
        self.ui.keyboard_focus_visible = false;
        self.ui.update_pointer(logical);
        if self.ui.can_close() && CLOSE_BUTTON_RECT.contains(logical) {
            // SAFETY: `self.hwnd` is owned by this thread.
            if let Err(err) = unsafe { DestroyWindow(self.hwnd) } {
                eprintln!("DestroyWindow: {err}");
            }
            return;
        }
        if self.ui.has_primary_button() && PRIMARY_BUTTON_RECT.contains(logical) {
            self.start_install();
            return;
        }
        // SAFETY: `ReleaseCapture` takes no pointers and ends mouse capture before NC drag.
        if let Err(err) = unsafe { ReleaseCapture() } {
            eprintln!("ReleaseCapture: {err}");
        }
        // SAFETY: `SendMessageW(WM_NCLBUTTONDOWN, HTCAPTION)` initiates standard frameless window drag.
        let _ = unsafe {
            SendMessageW(
                self.hwnd,
                WM_NCLBUTTONDOWN,
                Some(WPARAM(usize::try_from(HTCAPTION).unwrap_or(2))),
                Some(LPARAM(0)),
            )
        };
    }

    pub(crate) fn on_key_down(&mut self, vk: u16) {
        if vk == VK_ESCAPE.0 && self.ui.can_close() {
            // SAFETY: `self.hwnd` is owned by this thread.
            if let Err(err) = unsafe { DestroyWindow(self.hwnd) } {
                eprintln!("DestroyWindow: {err}");
            }
        } else if vk == VK_TAB.0 {
            self.ui.cycle_focus();
            self.paint_now();
        } else if vk == VK_RETURN.0 || vk == VK_SPACE.0 {
            self.ui.keyboard_focus_visible = true;
            match self.ui.focus {
                FocusTarget::Primary if self.ui.has_primary_button() => self.start_install(),
                FocusTarget::Close if self.ui.can_close() => {
                    // SAFETY: `self.hwnd` is owned by this thread.
                    if let Err(err) = unsafe { DestroyWindow(self.hwnd) } {
                        eprintln!("DestroyWindow: {err}");
                    }
                }
                _ => {}
            }
        }
    }
}
