use std::sync::{Arc, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use friday_core::writer::{WriterFixtureHarness, WriterTarget, deliver::snapshot_focused};
use friday_platform::{CharRange, Rect, TextField};
use gtk::prelude::*;
use tauri::AppHandle;

struct Widgets {
    window: gtk::Window,
    view: gtk::TextView,
    field: gtk::Entry,
    secure: gtk::Entry,
}

enum FixtureCmd {
    SetView {
        text: String,
        sel: CharRange,
        done: mpsc::Sender<()>,
    },
    FocusSecondary(mpsc::Sender<()>),
    FocusSecure {
        secret: String,
        done: mpsc::Sender<()>,
    },
    ReadTexts(mpsc::Sender<(String, String, String)>),
    Bounds(mpsc::Sender<Option<Rect>>),
    Close(mpsc::Sender<()>),
}

pub(super) struct LinuxWriterFixture {
    app: AppHandle,
    field: Arc<dyn TextField>,
    cmd_tx: mpsc::Sender<FixtureCmd>,
}

impl LinuxWriterFixture {
    pub(super) fn open(app: &AppHandle, field: Arc<dyn TextField>) -> Result<Self, String> {
        let (ready_tx, ready_rx) = mpsc::channel();
        let (cmd_tx, cmd_rx) = mpsc::channel::<FixtureCmd>();
        let handle = app.clone();
        app.run_on_main_thread(move || {
            let widgets = build_window();
            let _sent = ready_tx.send(());
            let _source = gtk::glib::timeout_add_local(Duration::from_millis(15), move || {
                while let Ok(cmd) = cmd_rx.try_recv() {
                    if !apply_cmd(&widgets, cmd) {
                        return gtk::glib::ControlFlow::Break;
                    }
                }
                gtk::glib::ControlFlow::Continue
            });
        })
        .map_err(|err| format!("schedule linux writer fixture: {err}"))?;
        ready_rx
            .recv_timeout(Duration::from_secs(5))
            .map_err(|err| format!("wait for linux writer fixture: {err}"))?;
        let fixture = Self {
            app: handle,
            field,
            cmd_tx,
        };
        let deadline = Instant::now() + Duration::from_secs(8);
        while Instant::now() < deadline {
            if matches!(fixture.field.focused(), Ok(Some(_))) {
                return Ok(fixture);
            }
            thread::sleep(Duration::from_millis(50));
        }
        Err("linux writer fixture never exposed an AT-SPI focused field".to_owned())
    }

    pub(super) fn view_bounds(&self) -> Option<Rect> {
        let (tx, rx) = mpsc::channel();
        let _sent = self.cmd_tx.send(FixtureCmd::Bounds(tx));
        rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
    }

    pub(super) fn close(&self) {
        let (tx, rx) = mpsc::channel();
        if self.cmd_tx.send(FixtureCmd::Close(tx)).is_ok() {
            let _done = rx.recv_timeout(Duration::from_secs(2));
        }
        let _ = &self.app;
    }

    fn read_all(&self) -> (String, String, String) {
        let (tx, rx) = mpsc::channel();
        let _sent = self.cmd_tx.send(FixtureCmd::ReadTexts(tx));
        rx.recv_timeout(Duration::from_secs(2)).unwrap_or_default()
    }
}

impl WriterFixtureHarness for LinuxWriterFixture {
    fn text_field(&self) -> Arc<dyn TextField> {
        Arc::clone(&self.field)
    }

    fn set_view(&self, text: &str, selection: CharRange) -> Option<WriterTarget> {
        let (tx, rx) = mpsc::channel();
        let _sent = self.cmd_tx.send(FixtureCmd::SetView {
            text: text.to_owned(),
            sel: selection,
            done: tx,
        });
        let _ok = rx.recv_timeout(Duration::from_secs(2));
        let deadline = Instant::now() + Duration::from_secs(3);
        while Instant::now() < deadline {
            if let Ok(target) = snapshot_focused(&*self.field)
                && target.text == text
                && target.selection == selection
            {
                return Some(target);
            }
            thread::sleep(Duration::from_millis(25));
        }
        snapshot_focused(&*self.field).ok()
    }

    fn focus_secondary(&self) {
        let (tx, rx) = mpsc::channel();
        let _sent = self.cmd_tx.send(FixtureCmd::FocusSecondary(tx));
        let _ok = rx.recv_timeout(Duration::from_secs(2));
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if let Ok(Some(f)) = self.field.focused()
                && !f.secure
                && f.text.is_empty()
            {
                break;
            }
            thread::sleep(Duration::from_millis(25));
        }
    }

    fn focus_secure(&self, secret: &str) {
        let (tx, rx) = mpsc::channel();
        let _sent = self.cmd_tx.send(FixtureCmd::FocusSecure {
            secret: secret.to_owned(),
            done: tx,
        });
        let _ok = rx.recv_timeout(Duration::from_secs(2));
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if matches!(self.field.focused(), Ok(Some(f)) if f.secure) {
                break;
            }
            thread::sleep(Duration::from_millis(25));
        }
    }

    fn view_text(&self) -> String {
        self.read_all().0
    }

    fn field_text(&self) -> String {
        self.read_all().1
    }

    fn secure_text(&self) -> String {
        self.read_all().2
    }
}

fn build_window() -> Widgets {
    let window = gtk::Window::new(gtk::WindowType::Toplevel);
    window.set_title("Friday writer selftest");
    window.set_default_size(560, 340);
    window.set_border_width(24);
    let container = gtk::Box::new(gtk::Orientation::Vertical, 12);
    let header = gtk::Label::new(Some("Alex: Are you free for lunch around 3?"));
    header.set_halign(gtk::Align::Start);
    let view = gtk::TextView::new();
    view.set_wrap_mode(gtk::WrapMode::WordChar);
    view.set_size_request(500, 140);
    let frame = gtk::Frame::new(None);
    frame.add(&view);
    let field = gtk::Entry::new();
    field.set_placeholder_text(Some("Secondary note"));
    let secure = gtk::Entry::new();
    secure.set_visibility(false);
    secure.set_placeholder_text(Some("Password"));
    container.pack_start(&header, false, false, 0);
    container.pack_start(&frame, true, true, 0);
    container.pack_start(&field, false, false, 0);
    container.pack_start(&secure, false, false, 0);
    window.add(&container);
    window.show_all();
    window.present();
    view.grab_focus();
    Widgets {
        window,
        view,
        field,
        secure,
    }
}

fn apply_cmd(w: &Widgets, cmd: FixtureCmd) -> bool {
    match cmd {
        FixtureCmd::SetView { text, sel, done } => {
            if let Some(buf) = w.view.buffer() {
                buf.set_text(&text);
                #[expect(
                    clippy::cast_possible_truncation,
                    clippy::cast_possible_wrap,
                    reason = "selftest fixture text lengths fit in i32"
                )]
                {
                    let start = buf.iter_at_offset(sel.start as i32);
                    let end = buf.iter_at_offset((sel.start + sel.len) as i32);
                    buf.select_range(&start, &end);
                }
            }
            w.window.present();
            w.view.grab_focus();
            let _sent = done.send(());
            true
        }
        FixtureCmd::FocusSecondary(done) => {
            w.field.set_text("");
            w.window.present();
            w.field.grab_focus();
            let _sent = done.send(());
            true
        }
        FixtureCmd::FocusSecure { secret, done } => {
            w.secure.set_text(&secret);
            w.window.present();
            w.secure.grab_focus();
            let _sent = done.send(());
            true
        }
        FixtureCmd::ReadTexts(done) => {
            let view_text = w
                .view
                .buffer()
                .and_then(|b| b.text(&b.start_iter(), &b.end_iter(), false))
                .map(|s| s.to_string())
                .unwrap_or_default();
            let field_text = w.field.text().to_string();
            let secure_text = w.secure.text().to_string();
            let _sent = done.send((view_text, field_text, secure_text));
            true
        }
        FixtureCmd::Bounds(done) => {
            let alloc = w.view.allocation();
            let (wx, wy) = w.window.position();
            let rect = Rect {
                x: f64::from(wx + alloc.x()),
                y: f64::from(wy + alloc.y()),
                width: f64::from(alloc.width().max(320)),
                height: f64::from(alloc.height().max(120)),
            };
            let _sent = done.send(Some(rect));
            true
        }
        FixtureCmd::Close(done) => {
            w.window.close();
            let _sent = done.send(());
            false
        }
    }
}
