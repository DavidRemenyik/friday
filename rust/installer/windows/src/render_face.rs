use crate::face::{EyePose, EyeShape, FacePose, Point2D};
use crate::ui_state::RectF;
use tiny_skia::{
    Color, FillRule, LineCap, LineJoin, Mask, Paint, Path, PathBuilder, Pixmap, Rect, Stroke,
    Transform,
};

const HAPPY_CHEEK: f32 = 0.22;

pub fn draw_face(pixmap: &mut Pixmap, pose: &FacePose, rect: RectF, scale: f32) {
    let rx = rect.x * scale;
    let ry = rect.y * scale;
    let rw = rect.w * scale;
    let rh = rect.h * scale;

    let w = (rw * 0.28).min(rh * 0.33);
    let h = w * 1.38;
    let gap = w * 0.42;
    let k = w / 9.0;
    let drift_x = f32::midpoint(pose.left.look.x, pose.right.look.x);
    let drift_y = f32::midpoint(pose.left.look.y, pose.right.look.y);
    let cx = rx + rw * 0.5 + pose.offset.x * k + drift_x * w * 0.22;
    let cy = ry + rh * 0.5 + pose.offset.y * k + drift_y * w * 0.22 * 0.75;

    let half_span = f32::midpoint(gap, w);
    let left_center = Point2D::new(cx - half_span, cy);
    let right_center = Point2D::new(cx + half_span, cy);
    draw_eye(pixmap, pose.left, left_center, w, h * pose.stretch);
    draw_eye(pixmap, pose.right, right_center, w, h * pose.stretch);
}

fn draw_eye(pixmap: &mut Pixmap, eye: EyePose, center: Point2D, w: f32, h: f32) {
    let mut white_paint = Paint::default();
    white_paint.set_color(Color::WHITE);
    white_paint.anti_alias = true;

    let stroke = Stroke {
        width: (w * 0.26).max(1.4),
        line_cap: LineCap::Round,
        line_join: LineJoin::Round,
        ..Stroke::default()
    };

    match eye.shape {
        EyeShape::Happy => {
            let mut pb = PathBuilder::new();
            pb.move_to(center.x - w * 0.5, center.y + h * 0.12);
            pb.quad_to(
                center.x,
                center.y - h * 0.42,
                center.x + w * 0.5,
                center.y + h * 0.12,
            );
            if let Some(path) = pb.finish() {
                pixmap.stroke_path(&path, &white_paint, &stroke, Transform::identity(), None);
            }
            return;
        }
        EyeShape::Cross => {
            let r = w * 0.42;
            let mut pb = PathBuilder::new();
            pb.move_to(center.x - r, center.y - r);
            pb.line_to(center.x + r, center.y + r);
            pb.move_to(center.x + r, center.y - r);
            pb.line_to(center.x - r, center.y + r);
            if let Some(path) = pb.finish() {
                pixmap.stroke_path(&path, &white_paint, &stroke, Transform::identity(), None);
            }
            return;
        }
        EyeShape::Open => {}
    }

    let open = eye.open.clamp(0.0, 1.4);
    if open < 0.16 {
        let mut pb = PathBuilder::new();
        pb.move_to(center.x - w * 0.5, center.y);
        pb.quad_to(center.x, center.y + h * 0.22, center.x + w * 0.5, center.y);
        if let Some(path) = pb.finish() {
            pixmap.stroke_path(&path, &white_paint, &stroke, Transform::identity(), None);
        }
        return;
    }

    let full = h * open.max(1.0);
    let Some(eye_path) = ellipse_path(center.x - w * 0.5, center.y - full * 0.5, w, full) else {
        return;
    };

    let lid_path = build_lid_path(center, w, full, open);
    let lid_mask = lid_path.as_ref().and_then(|path| {
        let mut mask = Mask::new(pixmap.width(), pixmap.height())?;
        mask.fill_path(path, FillRule::Winding, true, Transform::identity());
        Some(mask)
    });
    pixmap.fill_path(
        &eye_path,
        &white_paint,
        FillRule::Winding,
        Transform::identity(),
        lid_mask.as_ref(),
    );

    let Some(mut eye_clip) = Mask::new(pixmap.width(), pixmap.height()) else {
        return;
    };
    eye_clip.fill_path(&eye_path, FillRule::Winding, true, Transform::identity());
    if let Some(path) = lid_path.as_ref() {
        eye_clip.intersect_path(path, FillRule::Winding, true, Transform::identity());
    }

    let pupil_r = w * 0.30 * eye.pupil;
    let horiz_limit = (w * 0.5 - pupil_r - w * 0.05).max(0.0);
    let vert_limit = (full * 0.5 - pupil_r - w * 0.05).max(0.0);
    let px = center.x + eye.look.x * horiz_limit;
    let py = center.y + eye.look.y * vert_limit;

    if let Some(pupil_path) = ellipse_path(px - pupil_r, py - pupil_r, pupil_r * 2.0, pupil_r * 2.0)
    {
        let mut black_paint = Paint::default();
        black_paint.set_color(Color::BLACK);
        black_paint.anti_alias = true;
        pixmap.fill_path(
            &pupil_path,
            &black_paint,
            FillRule::Winding,
            Transform::identity(),
            Some(&eye_clip),
        );
    }
}

fn build_lid_path(center: Point2D, w: f32, full: f32, open: f32) -> Option<Path> {
    let cut = full * (1.0 - open).max(HAPPY_CHEEK);
    if cut <= 0.0 {
        return None;
    }
    let bottom = center.y + full * 0.5 - cut;
    let mut pb = PathBuilder::new();
    pb.move_to(center.x - w, center.y - full);
    pb.line_to(center.x + w, center.y - full);
    pb.line_to(center.x + w, bottom + cut * 0.7);
    pb.quad_to(
        center.x,
        bottom - cut * 1.1,
        center.x - w,
        bottom + cut * 0.7,
    );
    pb.close();
    pb.finish()
}

fn ellipse_path(x: f32, y: f32, w: f32, h: f32) -> Option<Path> {
    let rect = Rect::from_xywh(x, y, w, h)?;
    let mut pb = PathBuilder::new();
    pb.push_oval(rect);
    pb.finish()
}
