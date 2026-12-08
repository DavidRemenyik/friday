use friday_platform::{DisplayId, FieldText, GridPoint, Rect, ScrollDirection, WindowInfo};

const EDGE_SCROLL_CLICKS: u32 = 200;
const PIXELS_PER_SCROLL_CLICK: f64 = 100.0;
const PAGE_FRACTION: f64 = 0.8;
const TYPED_TAIL_CHARS: usize = 80;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ScreenTarget {
    pub display: DisplayId,
    pub number: usize,
    pub bounds: Rect,
}

pub fn map_screenshot_point(
    x: f64,
    y: f64,
    target: ScreenTarget,
) -> Result<(GridPoint, (f64, f64)), String> {
    if !target.bounds.width.is_finite()
        || !target.bounds.height.is_finite()
        || target.bounds.width <= 0.0
        || target.bounds.height <= 0.0
    {
        return Err("Screenshot display bounds are invalid.".to_owned());
    }
    let grid = GridPoint::new(x, y)
        .ok_or_else(|| "Coordinates x and y must be finite numbers in 0-1000.".to_owned())?;
    let pixel = grid.desktop_pixel(target.bounds);
    Ok((grid, pixel))
}

pub fn parse_scroll(
    pages: f64,
    to: &str,
    horizontal: bool,
    bounds: Rect,
) -> Result<(ScrollDirection, u32), String> {
    let edge = to.trim().to_ascii_lowercase();
    match edge.as_str() {
        "top" | "start" | "left" => {
            let dir = if horizontal {
                ScrollDirection::Left
            } else {
                ScrollDirection::Up
            };
            Ok((dir, EDGE_SCROLL_CLICKS))
        }
        "bottom" | "end" | "right" => {
            let dir = if horizontal {
                ScrollDirection::Right
            } else {
                ScrollDirection::Down
            };
            Ok((dir, EDGE_SCROLL_CLICKS))
        }
        "" => {
            if !pages.is_finite() || pages == 0.0 {
                return Err("Pass pages or to".to_owned());
            }
            let axis = if horizontal {
                bounds.width
            } else {
                bounds.height
            };
            let pixels = pages.abs() * axis.max(1.0) * PAGE_FRACTION;
            #[expect(
                clippy::cast_possible_truncation,
                clippy::cast_sign_loss,
                reason = "clamped positive value in 1.0..=200.0 fits in u32"
            )]
            let clicks = (pixels / PIXELS_PER_SCROLL_CLICK)
                .round()
                .clamp(1.0, f64::from(EDGE_SCROLL_CLICKS)) as u32;
            let dir = if horizontal {
                if pages < 0.0 {
                    ScrollDirection::Left
                } else {
                    ScrollDirection::Right
                }
            } else if pages < 0.0 {
                ScrollDirection::Up
            } else {
                ScrollDirection::Down
            };
            Ok((dir, clicks.max(1)))
        }
        _ => Err("to must be top or bottom".to_owned()),
    }
}

pub(crate) fn find_window_at(windows: &[WindowInfo], px: f64, py: f64) -> Option<&WindowInfo> {
    let contains = |w: &&WindowInfo| {
        !w.hidden
            && !w.minimized
            && w.bounds.is_some_and(|b| {
                px >= b.x && px < b.x + b.width && py >= b.y && py < b.y + b.height
            })
    };
    windows
        .iter()
        .find(|w| w.focused && contains(w))
        .or_else(|| windows.iter().find(contains))
}

pub(crate) fn format_window_label(win: &WindowInfo) -> String {
    let app = win.app.trim();
    let title = win.title.trim();
    match (app.is_empty(), title.is_empty()) {
        (true, true) => "unknown".to_owned(),
        (false, true) => app.to_owned(),
        (true, false) => title.to_owned(),
        (false, false) => format!("{app} ({title})"),
    }
}

pub(crate) fn format_focused_field(info: Option<&FieldText>) -> String {
    let Some(info) = info else {
        return "no focused field".to_owned();
    };
    let app = non_empty_or(&info.app, "app");
    if info.secure {
        return format!("{app} password field, which does not report its text: look at the screen");
    }
    let tail = one_line_tail(&info.text, TYPED_TAIL_CHARS);
    if tail.is_empty() {
        format!("{app} field, which does not report its text: look at the screen")
    } else {
        format!("{app} field now ending \"{tail}\"")
    }
}

fn non_empty_or<'a>(value: &'a str, fallback: &'a str) -> &'a str {
    let trimmed = value.trim();
    if trimmed.is_empty() {
        fallback
    } else {
        trimmed
    }
}

fn one_line_tail(text: &str, max_chars: usize) -> String {
    let count = text.chars().count();
    let tail: String = text.chars().skip(count.saturating_sub(max_chars)).collect();
    tail.split_whitespace().collect::<Vec<_>>().join(" ")
}
