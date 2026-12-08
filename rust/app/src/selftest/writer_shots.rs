use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

use friday_core::writer::{
    EDIT_IDLE_HINT, FieldFacePhase, FieldFaceSnapshot, UiPoint, UiRect, WriterFixtureHarness,
    WriterMode, WriterUiSnapshot,
};
use friday_platform::{CaptureRequest, CharRange, DisplayId, Rect};
use tauri::AppHandle;

use super::png::write_rgba_png;
use crate::platform::Host;
use crate::writer_overlay;

pub(super) fn parse_shot_dir(args: &[String]) -> Option<PathBuf> {
    args.windows(2)
        .find(|w| w.first().map(String::as_str) == Some("--shot-dir"))
        .and_then(|w| w.get(1))
        .map(PathBuf::from)
}

pub(super) fn capture_shots(
    handle: &AppHandle,
    host: &Host,
    fixture: &Arc<impl WriterFixtureHarness>,
    raw_bounds: Option<Rect>,
    out_dir: &Path,
) -> bool {
    let Some(primary) = host
        .screen()
        .displays()
        .ok()
        .and_then(|d| d.into_iter().next())
    else {
        eprintln!("writer shots: no display");
        return false;
    };
    let anchor = Some(resolve_shot_anchor(raw_bounds, primary.bounds));

    let _t = fixture.set_view("i can meet tomorow at 3.", CharRange { start: 24, len: 0 });
    writer_overlay::sync(
        handle,
        &WriterUiSnapshot {
            mode: WriterMode::Edit {
                hint: EDIT_IDLE_HINT.to_owned(),
                listening: false,
                transcribing: false,
                mic_level: 0.0,
                clarify_messages: Vec::new(),
                clarify_question: None,
            },
            anchor,
            field_face: FieldFaceSnapshot {
                visible: true,
                anchor,
                caret: anchor.map(|r| UiPoint {
                    x: r.x + 40.0,
                    y: r.y + r.height / 2.0,
                }),
                phase: FieldFacePhase::Idle,
                mic_closed: false,
                mic_level: 0.0,
                out_level: 0.0,
            },
        },
    );
    thread::sleep(Duration::from_millis(2000));
    if !save_capture(host, primary.id, &out_dir.join("writer-edit-bar.png")) {
        return false;
    }

    let _t = fixture.set_view(
        "Sounds good, see you at 3!",
        CharRange { start: 26, len: 0 },
    );
    writer_overlay::sync(
        handle,
        &WriterUiSnapshot {
            mode: WriterMode::Hidden,
            anchor: None,
            field_face: FieldFaceSnapshot {
                visible: true,
                anchor,
                caret: anchor.map(|r| UiPoint {
                    x: r.x + 180.0,
                    y: r.y + 15.0,
                }),
                phase: FieldFacePhase::Speaking,
                mic_closed: false,
                mic_level: 0.0,
                out_level: 0.45,
            },
        },
    );
    thread::sleep(Duration::from_millis(1200));
    save_capture(host, primary.id, &out_dir.join("writer-written-reply.png"))
}

#[cfg(target_os = "linux")]
fn resolve_shot_anchor(_raw: Option<Rect>, screen: Rect) -> UiRect {
    let is_kde = std::env::var("XDG_CURRENT_DESKTOP")
        .unwrap_or_default()
        .to_ascii_lowercase()
        .contains("kde");
    if is_kde {
        let wx = screen.x + (screen.width - 560.0) / 2.0;
        let wy = screen.y + (screen.height - 340.0) / 2.0;
        return UiRect {
            x: wx + 24.0,
            y: wy + 78.0,
            width: 512.0,
            height: 140.0,
        };
    }
    UiRect {
        x: 96.0,
        y: 150.0,
        width: 480.0,
        height: 120.0,
    }
}

#[cfg(not(target_os = "linux"))]
fn resolve_shot_anchor(raw: Option<Rect>, screen: Rect) -> UiRect {
    raw.map_or(
        UiRect {
            x: screen.x + 240.0,
            y: screen.y + 260.0,
            width: 490.0,
            height: 140.0,
        },
        UiRect::from,
    )
}

fn save_capture(host: &Host, display: DisplayId, path: &Path) -> bool {
    let Ok(frame) = host.screen().capture(CaptureRequest {
        display: Some(display),
        cursor: false,
    }) else {
        eprintln!("writer shots: capture failed for {}", path.display());
        return false;
    };
    if let Err(err) = write_rgba_png(path, frame.width, frame.height, &frame.rgba) {
        eprintln!("writer shots: {err}");
        return false;
    }
    true
}
