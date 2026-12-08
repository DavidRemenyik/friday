use friday_platform::Rect;

use crate::screen::image_ops::{decode_rgba, encode_jpeg};
use crate::screen::lasso::LassoPoint;

pub fn smooth_points(points: &[LassoPoint]) -> Vec<LassoPoint> {
    let Some(&first) = points.first() else {
        return Vec::new();
    };
    if points.len() <= 2 {
        return points.to_vec();
    }
    let mut out = Vec::with_capacity(points.len().saturating_mul(6));
    out.push(first);
    let mut prev = first;
    for pair in points.windows(2).skip(1) {
        if let &[ctrl, next] = pair {
            let mid = LassoPoint::new(f64::midpoint(ctrl.x, next.x), f64::midpoint(ctrl.y, next.y));
            subdivide_quad(prev, ctrl, mid, &mut out);
            prev = mid;
        }
    }
    if let Some(&last) = points.last() {
        out.push(last);
    }
    out
}

fn subdivide_quad(p0: LassoPoint, p1: LassoPoint, p2: LassoPoint, out: &mut Vec<LassoPoint>) {
    const STEPS: usize = 6;
    for step in 1..=STEPS {
        #[expect(clippy::cast_precision_loss, reason = "step index 1..=6 fits in f64")]
        let t = step as f64 / STEPS as f64;
        let inv = 1.0 - t;
        let x = inv * inv * p0.x + 2.0 * inv * t * p1.x + t * t * p2.x;
        let y = inv * inv * p0.y + 2.0 * inv * t * p1.y + t * t * p2.y;
        out.push(LassoPoint::new(x, y));
    }
}

pub fn mark_jpeg(jpeg: &[u8], path: &[LassoPoint], bounds: Rect, quality: u8) -> Option<Vec<u8>> {
    let (w, h, rgba) = decode_rgba(jpeg).ok()?;
    let marked = mark_rgba(&rgba, w, h, path, bounds)?;
    encode_jpeg(&marked, w, h, quality).ok()
}

pub fn mark_rgba(
    rgba: &[u8],
    width: u32,
    height: u32,
    path: &[LassoPoint],
    bounds: Rect,
) -> Option<Vec<u8>> {
    if path.len() < 2 || bounds.width <= 0.0 || bounds.height <= 0.0 || width == 0 || height == 0 {
        return None;
    }
    let wf = f64::from(width);
    let hf = f64::from(height);
    let mapped: Vec<LassoPoint> = path
        .iter()
        .map(|p| {
            LassoPoint::new(
                (p.x - bounds.x) / bounds.width * wf,
                (p.y - bounds.y) / bounds.height * hf,
            )
        })
        .collect();
    let polyline = smooth_points(&mapped);
    let mut canvas = rgba.to_vec();
    let outer_radius = (wf / 140.0).max(10.0) * 0.5;
    let inner_radius = (wf / 230.0).max(5.0) * 0.5;
    stroke_polyline(
        &mut canvas,
        width,
        height,
        &polyline,
        outer_radius,
        [8, 13, 31],
        0.85,
    );
    stroke_polyline(
        &mut canvas,
        width,
        height,
        &polyline,
        inner_radius,
        [38, 166, 255],
        1.0,
    );
    Some(canvas)
}

fn stroke_polyline(
    canvas: &mut [u8],
    width: u32,
    height: u32,
    polyline: &[LassoPoint],
    radius: f64,
    rgb: [u8; 3],
    alpha: f64,
) {
    let w_i = i32::try_from(width).unwrap_or(i32::MAX);
    let h_i = i32::try_from(height).unwrap_or(i32::MAX);
    for seg in polyline.windows(2) {
        let &[a, b] = seg else {
            continue;
        };
        let min_x = floor_i32((a.x.min(b.x) - radius - 1.0).max(0.0));
        let max_x = ceil_i32((a.x.max(b.x) + radius + 1.0).min(f64::from(w_i - 1)));
        let min_y = floor_i32((a.y.min(b.y) - radius - 1.0).max(0.0));
        let max_y = ceil_i32((a.y.max(b.y) + radius + 1.0).min(f64::from(h_i - 1)));
        let dx = b.x - a.x;
        let dy = b.y - a.y;
        let len_sq = dx * dx + dy * dy;
        for py in min_y..=max_y {
            for px in min_x..=max_x {
                let fx = f64::from(px) + 0.5;
                let fy = f64::from(py) + 0.5;
                let t = if len_sq > 0.0 {
                    (((fx - a.x) * dx + (fy - a.y) * dy) / len_sq).clamp(0.0, 1.0)
                } else {
                    0.0
                };
                let dist = (fx - (a.x + dx * t)).hypot(fy - (a.y + dy * t));
                if dist <= radius + 0.75 {
                    let cov = ((radius + 0.75 - dist) / 1.5).clamp(0.0, 1.0) * alpha;
                    blend_pixel(canvas, width, px, py, rgb, cov);
                }
            }
        }
    }
}

fn blend_pixel(canvas: &mut [u8], width: u32, x: i32, y: i32, rgb: [u8; 3], alpha: f64) {
    let Ok(ux) = usize::try_from(x) else { return };
    let Ok(uy) = usize::try_from(y) else { return };
    let Ok(uw) = usize::try_from(width) else {
        return;
    };
    let idx = uy.saturating_mul(uw).saturating_add(ux).saturating_mul(4);
    if let Some([dr, dg, db, da]) = canvas.get_mut(idx..idx + 4) {
        let inv = 1.0 - alpha;
        *dr = clamp_u8(f64::from(rgb[0]) * alpha + f64::from(*dr) * inv);
        *dg = clamp_u8(f64::from(rgb[1]) * alpha + f64::from(*dg) * inv);
        *db = clamp_u8(f64::from(rgb[2]) * alpha + f64::from(*db) * inv);
        *da = 255;
    }
}

fn floor_i32(v: f64) -> i32 {
    #[expect(
        clippy::cast_possible_truncation,
        reason = "clamped screen coordinate fits in i32"
    )]
    {
        v.floor() as i32
    }
}

fn ceil_i32(v: f64) -> i32 {
    #[expect(
        clippy::cast_possible_truncation,
        reason = "clamped screen coordinate fits in i32"
    )]
    {
        v.ceil() as i32
    }
}

fn clamp_u8(v: f64) -> u8 {
    #[expect(
        clippy::cast_possible_truncation,
        clippy::cast_sign_loss,
        reason = "value is clamped to 0.0..=255.0 before cast"
    )]
    {
        v.round().clamp(0.0, 255.0) as u8
    }
}
