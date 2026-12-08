use std::collections::BTreeSet;
use std::f64::consts::PI;
use std::sync::{Arc, Mutex, PoisonError};

use friday_platform::{
    CaptureOptions, Display, DisplayId, Frame, InstalledApp, OwnWindows, PlatformError, Rect,
    Screen,
};
use serde_json::json;

use super::desktop_format::{AppMatch, select_app_match};
use super::display_layout::describe_displays;
use super::displays::ScreenService;
use super::image_ops::{
    brightness_grid, decode_rgba, encode_jpeg, image_distance, square_pad_jpeg,
};
use super::lasso::{LassoPoint, LassoState, has_stroke};
use super::lasso_mark::mark_jpeg;
use super::lesson_store::{extract_lesson_title, statements, unfenced};

pub(super) type TestResult = Result<(), Box<dyn std::error::Error>>;

#[derive(Debug)]
pub(super) struct FakeScreen {
    pub(super) displays: Vec<Display>,
    pub(super) pointer: Mutex<DisplayId>,
    pub(super) last_own_windows: Mutex<Option<OwnWindows>>,
}

impl Screen for FakeScreen {
    fn displays(&self) -> Result<Vec<Display>, PlatformError> {
        Ok(self.displays.clone())
    }

    fn capture_with(&self, options: CaptureOptions) -> Result<Frame, PlatformError> {
        *self
            .last_own_windows
            .lock()
            .unwrap_or_else(PoisonError::into_inner) = Some(options.own_windows);
        let disp = options
            .display
            .and_then(|id| self.displays.iter().find(|d| d.id == id))
            .or_else(|| self.displays.first())
            .ok_or_else(|| PlatformError::unsupported("screen", "no fake display"))?;
        Ok(Frame {
            display: disp.id,
            bounds: disp.bounds,
            width: 32,
            height: 20,
            rgba: vec![200u8; 32 * 20 * 4],
        })
    }

    fn pointer_display(&self) -> Result<Option<DisplayId>, PlatformError> {
        Ok(Some(
            *self.pointer.lock().unwrap_or_else(PoisonError::into_inner),
        ))
    }
}

#[test]
fn describe_displays_orders_left_to_right_and_labels_relative_to_main() {
    let raw = vec![
        Display {
            id: DisplayId(2),
            name: "HDMI-1".to_owned(),
            bounds: Rect {
                x: 1920.0,
                y: 0.0,
                width: 1920.0,
                height: 1080.0,
            },
            scale: 1.0,
        },
        Display {
            id: DisplayId(1),
            name: "DP-1".to_owned(),
            bounds: Rect {
                x: 0.0,
                y: 0.0,
                width: 1920.0,
                height: 1080.0,
            },
            scale: 1.0,
        },
    ];
    let info = describe_displays(&raw);
    assert_eq!(info.len(), 2);
    assert_eq!(
        info.first().map(|d| d.summary.as_str()),
        Some("screen 1: DP-1, main")
    );
    assert_eq!(
        info.get(1).map(|d| d.summary.as_str()),
        Some("screen 2: HDMI-1, right of the main one")
    );
}

#[test]
fn show_screen_pins_until_pointer_moves_to_another_display() {
    let fake = Arc::new(FakeScreen {
        displays: vec![
            Display {
                id: DisplayId(1),
                name: "DP-1".to_owned(),
                bounds: Rect {
                    x: 0.0,
                    y: 0.0,
                    width: 1920.0,
                    height: 1080.0,
                },
                scale: 1.0,
            },
            Display {
                id: DisplayId(2),
                name: "HDMI-1".to_owned(),
                bounds: Rect {
                    x: 1920.0,
                    y: 0.0,
                    width: 1920.0,
                    height: 1080.0,
                },
                scale: 1.0,
            },
        ],
        pointer: Mutex::new(DisplayId(1)),
        last_own_windows: Mutex::new(None),
    });
    let service = ScreenService::new(fake.clone(), Arc::new(LassoState::default()));
    assert_eq!(service.shown_number(), 1);
    let reply = service.show(2);
    assert_eq!(reply.get("ok"), Some(&json!(true)));
    assert_eq!(service.shown_number(), 2);
    *fake.pointer.lock().unwrap_or_else(PoisonError::into_inner) = DisplayId(2);
    assert_eq!(service.shown_number(), 2);
    *fake.pointer.lock().unwrap_or_else(PoisonError::into_inner) = DisplayId(1);
    assert_eq!(service.shown_number(), 1);
}

#[test]
fn open_app_prefers_exact_then_running_else_returns_matches() {
    let apps = vec![
        InstalledApp {
            name: "Code".to_owned(),
            launch_id: "code".to_owned(),
        },
        InstalledApp {
            name: "Code Insiders".to_owned(),
            launch_id: "code-insiders".to_owned(),
        },
        InstalledApp {
            name: "Firefox".to_owned(),
            launch_id: "firefox".to_owned(),
        },
        InstalledApp {
            name: "Firefox Nightly".to_owned(),
            launch_id: "firefox-nightly".to_owned(),
        },
    ];
    let empty = BTreeSet::new();
    assert!(matches!(
        select_app_match("code", &apps, &empty),
        AppMatch::Chosen(a) if a.name == "Code"
    ));
    assert!(matches!(
        select_app_match("fire", &apps, &empty),
        AppMatch::Ambiguous(m) if m.len() == 2
    ));
    let running = BTreeSet::from(["firefoxnightly".to_owned()]);
    assert!(matches!(
        select_app_match("fire", &apps, &running),
        AppMatch::Chosen(a) if a.name == "Firefox Nightly"
    ));
}

#[test]
fn lasso_has_stroke_and_open_arc_mark_does_not_auto_close() -> TestResult {
    let loop_pts: Vec<LassoPoint> = (0..=40)
        .map(|i| {
            let a = f64::from(i) / 40.0 * 2.0 * PI;
            LassoPoint::new(600.0 + 150.0 * a.cos(), 400.0 + 100.0 * a.sin())
        })
        .collect();
    let jitter: Vec<LassoPoint> = (0..=4)
        .map(|i| LassoPoint::new(500.0 + f64::from(i) * 2.0, 500.0 + f64::from(i % 2) * 2.0))
        .collect();
    let open_arc: Vec<LassoPoint> = (0..=20)
        .map(|i| {
            let a = f64::from(i) / 20.0 * PI;
            LassoPoint::new(600.0 + 150.0 * a.cos(), 400.0 + 100.0 * a.sin())
        })
        .collect();
    assert!(has_stroke(&loop_pts));
    assert!(has_stroke(&open_arc));
    assert!(!has_stroke(&jitter));

    let white = vec![255u8; 1280 * 800 * 4];
    let jpeg = encode_jpeg(&white, 1280, 800, 90)?;
    let marked = mark_jpeg(
        &jpeg,
        &open_arc,
        Rect {
            x: 0.0,
            y: 0.0,
            width: 1280.0,
            height: 800.0,
        },
        90,
    )
    .ok_or("mark_jpeg returned None")?;
    let (w, h, rgba) = decode_rgba(&marked)?;
    assert_eq!((w, h), (1280, 800));
    let at = |x: usize, y: usize| -> Option<(u8, u8, u8)> {
        let i = (y * 1280 + x) * 4;
        Some((*rgba.get(i)?, *rgba.get(i + 1)?, *rgba.get(i + 2)?))
    };
    let on_arc = at(600, 500).ok_or("missing arc pixel")?;
    let chord_mid = at(600, 400).ok_or("missing chord pixel")?;
    assert!(on_arc.2 > 200 && on_arc.0 < 120);
    assert!(chord_mid.0 > 235 && chord_mid.1 > 235 && chord_mid.2 > 235);
    Ok(())
}

#[test]
fn helpers_parse_statements_fences_titles_and_image_ops() -> TestResult {
    assert_eq!(statements("```js\na();\nb();\npartial"), "a();\nb();\n");
    assert_eq!(
        unfenced("```javascript\nring(1,2,3,4);\n```"),
        "ring(1,2,3,4);"
    );
    assert_eq!(
        extract_lesson_title("lessonTitle(\"Cube 3D\");", "fallback"),
        "Cube 3D"
    );
    let (cw, ch, grid) = brightness_grid(&vec![255u8; 64 * 40 * 4], 64, 40);
    assert_eq!((cw, ch, grid.len()), (64, 40, 2560));
    let white = encode_jpeg(&vec![255u8; 160 * 100 * 4], 160, 100, 90)?;
    let padded = square_pad_jpeg(&white, 1000, 625, 1000)?;
    let (pw, ph, _) = decode_rgba(&padded)?;
    assert_eq!((pw, ph), (1000, 1000));
    assert!(image_distance(&white, None) > 0.9);
    assert!(image_distance(&white, Some(&white)) < 0.001);
    Ok(())
}
