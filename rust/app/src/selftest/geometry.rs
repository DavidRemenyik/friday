use friday_platform::{Display, Frame, GridPoint};
use tauri::{PhysicalPosition, PhysicalSize};

use super::fixture::FIXTURE_RGB;
use crate::island::HitRect;

const COLOR_TOLERANCE: u8 = 20;
const EDGE_MARGIN_CSS: f64 = 24.0;
const MIN_OUTSIDE_DIST_CSS: f64 = 40.0;

pub(super) struct WindowMetrics {
    pub(super) origin: PhysicalPosition<i32>,
    pub(super) size: PhysicalSize<u32>,
    pub(super) scale: f64,
}

pub(super) struct SamplePoints {
    pub(super) display: Display,
    pub(super) inside: (f64, f64),
    pub(super) outside: (f64, f64),
}

pub(super) fn compute_sample_points(
    displays: &[Display],
    metrics: &WindowMetrics,
    rects: &[HitRect],
) -> Result<SamplePoints, String> {
    let display = pick_display(displays, metrics.origin)?;
    let win_w = f64::from(metrics.size.width) / metrics.scale;
    let win_h = f64::from(metrics.size.height) / metrics.scale;

    let primary_rect = rects
        .iter()
        .copied()
        .max_by_key(|rect| i64::from(rect.width) * i64::from(rect.height))
        .ok_or_else(|| "no interactive hit rects reported".to_owned())?;

    let inside_css = (
        f64::from(primary_rect.x) + f64::from(primary_rect.width) / 2.0,
        f64::from(primary_rect.y) + f64::from(primary_rect.height) / 2.0,
    );
    let outside_css = pick_outside_point(win_w, win_h, rects)?;

    Ok(SamplePoints {
        inside: css_to_normalized(&display, metrics, win_w, inside_css)?,
        outside: css_to_normalized(&display, metrics, win_w, outside_css)?,
        display,
    })
}

pub(super) fn sample_rgb(frame: &Frame, (nx, ny): (f64, f64)) -> Result<[u8; 3], String> {
    if frame.width == 0 || frame.height == 0 {
        return Err("captured frame is empty".to_owned());
    }
    let px = clamp_index(nx * f64::from(frame.width), frame.width);
    let py = clamp_index(ny * f64::from(frame.height), frame.height);
    let offset = usize::try_from((u64::from(py) * u64::from(frame.width) + u64::from(px)) * 4)
        .map_err(|error| format!("pixel offset overflow: {error}"))?;
    let pixel = frame
        .rgba
        .get(offset..offset + 3)
        .ok_or_else(|| format!("pixel ({px},{py}) out of frame bounds"))?;
    match pixel {
        [r, g, b] => Ok([*r, *g, *b]),
        _ => Err("unexpected pixel slice length".to_owned()),
    }
}

pub(super) fn is_fixture_color(rgb: [u8; 3]) -> bool {
    rgb[0].abs_diff(FIXTURE_RGB[0]) <= COLOR_TOLERANCE
        && rgb[1].abs_diff(FIXTURE_RGB[1]) <= COLOR_TOLERANCE
        && rgb[2].abs_diff(FIXTURE_RGB[2]) <= COLOR_TOLERANCE
}

pub(super) fn to_grid((nx, ny): (f64, f64)) -> Result<GridPoint, String> {
    GridPoint::new(nx * GridPoint::MAX, ny * GridPoint::MAX)
        .ok_or_else(|| format!("invalid grid coordinates ({nx}, {ny})"))
}

fn pick_display(displays: &[Display], origin: PhysicalPosition<i32>) -> Result<Display, String> {
    #[cfg(not(target_os = "linux"))]
    {
        let (ox, oy) = (f64::from(origin.x), f64::from(origin.y));
        if let Some(found) = displays.iter().find(|display| {
            ox >= display.bounds.x
                && oy >= display.bounds.y
                && ox < display.bounds.x + display.bounds.width
                && oy < display.bounds.y + display.bounds.height
        }) {
            return Ok(found.clone());
        }
    }
    #[cfg(target_os = "linux")]
    let _ = origin;
    displays
        .first()
        .cloned()
        .ok_or_else(|| "no displays returned by platform".to_owned())
}

fn css_to_normalized(
    display: &Display,
    metrics: &WindowMetrics,
    win_logical_w: f64,
    (cx, cy): (f64, f64),
) -> Result<(f64, f64), String> {
    if display.bounds.width <= 0.0 || display.bounds.height <= 0.0 {
        return Err("display has non-positive bounds".to_owned());
    }
    #[cfg(target_os = "linux")]
    let (nx, ny) = {
        let _ = metrics;
        let rel_x = (display.bounds.width - win_logical_w) / 2.0 + cx;
        (rel_x / display.bounds.width, cy / display.bounds.height)
    };
    #[cfg(not(target_os = "linux"))]
    let (nx, ny) = {
        let _ = win_logical_w;
        let phys_x = f64::from(metrics.origin.x) + cx * metrics.scale;
        let phys_y = f64::from(metrics.origin.y) + cy * metrics.scale;
        (
            (phys_x - display.bounds.x) / display.bounds.width,
            (phys_y - display.bounds.y) / display.bounds.height,
        )
    };
    if !(0.0..1.0).contains(&nx) || !(0.0..1.0).contains(&ny) {
        return Err(format!(
            "sample point ({nx:.3}, {ny:.3}) is outside display"
        ));
    }
    Ok((nx, ny))
}

fn pick_outside_point(win_w: f64, win_h: f64, rects: &[HitRect]) -> Result<(f64, f64), String> {
    let min_x = EDGE_MARGIN_CSS;
    let max_x = win_w - EDGE_MARGIN_CSS;
    let min_y = EDGE_MARGIN_CSS;
    let max_y = win_h - EDGE_MARGIN_CSS;
    if max_x <= min_x || max_y <= min_y {
        return Err("island window too small for transparent sample point".to_owned());
    }
    let steps = 8_u32;
    let mut best: Option<((f64, f64), f64)> = None;
    for ix in 0..=steps {
        for iy in 0..=steps {
            let x = min_x + (max_x - min_x) * (f64::from(ix) / f64::from(steps));
            let y = min_y + (max_y - min_y) * (f64::from(iy) / f64::from(steps));
            let dist = rects
                .iter()
                .map(|rect| distance_to_rect(x, y, *rect))
                .fold(f64::INFINITY, f64::min);
            if best.is_none_or(|(_, best_dist)| dist > best_dist) {
                best = Some(((x, y), dist));
            }
        }
    }
    match best {
        Some((point, dist)) if dist >= MIN_OUTSIDE_DIST_CSS => Ok(point),
        Some((_, dist)) => Err(format!(
            "no transparent point at least {MIN_OUTSIDE_DIST_CSS}px from hit rects (best {dist:.1}px)"
        )),
        None => Err("failed to search island window for transparent point".to_owned()),
    }
}

fn distance_to_rect(x: f64, y: f64, rect: HitRect) -> f64 {
    let left = f64::from(rect.x);
    let top = f64::from(rect.y);
    let right = left + f64::from(rect.width);
    let bottom = top + f64::from(rect.height);
    let dx = if x < left {
        left - x
    } else if x > right {
        x - right
    } else {
        0.0
    };
    let dy = if y < top {
        top - y
    } else if y > bottom {
        y - bottom
    } else {
        0.0
    };
    dx.hypot(dy)
}

fn clamp_index(coord: f64, limit: u32) -> u32 {
    let max = limit.saturating_sub(1);
    let clamped = coord.floor().clamp(0.0, f64::from(max));
    #[expect(
        clippy::cast_possible_truncation,
        clippy::cast_sign_loss,
        reason = "clamped to 0.0..=f64::from(u32)"
    )]
    {
        clamped as u32
    }
}
