use crate::text::{FontSet, TextStyle};
use crate::ui_state::{
    CLOSE_BUTTON_RECT, FocusTarget, PRIMARY_BUTTON_RECT, PROGRESS_BAR_RECT, RectF, UiModel,
};
use tiny_skia::{Color, FillRule, LineCap, Paint, Path, PathBuilder, Pixmap, Stroke, Transform};

pub fn draw_close_button(pixmap: &mut Pixmap, ui: &UiModel, scale: f32) {
    if !ui.can_close() {
        return;
    }
    let hover_close = ui.hovered == Some(FocusTarget::Close);
    if hover_close && let Some(bg_path) = rounded_rect_path(CLOSE_BUTTON_RECT, 8.0, scale) {
        let mut paint = Paint::default();
        paint.set_color(Color::from_rgba8(255, 255, 255, 36));
        paint.anti_alias = true;
        pixmap.fill_path(
            &bg_path,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
    }

    if ui.keyboard_focus_visible && ui.focus == FocusTarget::Close {
        draw_focus_ring(pixmap, CLOSE_BUTTON_RECT, 8.0, scale);
    }

    let cx = (CLOSE_BUTTON_RECT.x + CLOSE_BUTTON_RECT.w * 0.5) * scale;
    let cy = (CLOSE_BUTTON_RECT.y + CLOSE_BUTTON_RECT.h * 0.5) * scale;
    let half = 4.5 * scale;
    let mut pb = PathBuilder::new();
    pb.move_to(cx - half, cy - half);
    pb.line_to(cx + half, cy + half);
    pb.move_to(cx + half, cy - half);
    pb.line_to(cx - half, cy + half);
    if let Some(path) = pb.finish() {
        let mut paint = Paint::default();
        let alpha = if hover_close { 235 } else { 150 };
        paint.set_color(Color::from_rgba8(255, 255, 255, alpha));
        paint.anti_alias = true;
        let stroke = Stroke {
            width: 1.6 * scale,
            line_cap: LineCap::Round,
            ..Stroke::default()
        };
        pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
    }
}

pub fn draw_primary_button(pixmap: &mut Pixmap, fonts: &FontSet, ui: &UiModel, scale: f32) {
    let fill_color = if ui.hovered == Some(FocusTarget::Primary) {
        Color::from_rgba8(102, 208, 252, 255)
    } else {
        Color::from_rgba8(56, 189, 247, 255)
    };
    if let Some(btn_path) = rounded_rect_path(PRIMARY_BUTTON_RECT, 21.0, scale) {
        let mut paint = Paint::default();
        paint.set_color(fill_color);
        paint.anti_alias = true;
        pixmap.fill_path(
            &btn_path,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
    }

    if ui.keyboard_focus_visible && ui.focus == FocusTarget::Primary {
        draw_focus_ring(pixmap, PRIMARY_BUTTON_RECT, 21.0, scale);
    }

    let cx = (PRIMARY_BUTTON_RECT.x + PRIMARY_BUTTON_RECT.w * 0.5) * scale;
    let baseline = (PRIMARY_BUTTON_RECT.y + 26.0) * scale;
    let btn_style = TextStyle {
        px: 14.0 * scale,
        bold: true,
        color: Color::from_rgba8(8, 26, 41, 255),
    };
    fonts.draw_centered(pixmap, ui.primary_label(), cx, baseline, btn_style);
}

pub fn draw_progress_bar(pixmap: &mut Pixmap, progress: f32, scale: f32) {
    if let Some(track) = rounded_rect_path(PROGRESS_BAR_RECT, 3.0, scale) {
        let mut paint = Paint::default();
        paint.set_color(Color::from_rgba8(255, 255, 255, 36));
        paint.anti_alias = true;
        pixmap.fill_path(
            &track,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
    }

    let clamped = progress.clamp(0.03, 1.0);
    let fill_rect = RectF::new(
        PROGRESS_BAR_RECT.x,
        PROGRESS_BAR_RECT.y,
        PROGRESS_BAR_RECT.w * clamped,
        PROGRESS_BAR_RECT.h,
    );
    if let Some(fill) = rounded_rect_path(fill_rect, 3.0, scale) {
        let mut paint = Paint::default();
        paint.set_color(Color::from_rgba8(56, 189, 247, 255));
        paint.anti_alias = true;
        pixmap.fill_path(
            &fill,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
    }
}

pub fn rounded_rect_path(rect: RectF, radius: f32, scale: f32) -> Option<Path> {
    let left = rect.x * scale;
    let top = rect.y * scale;
    let width = rect.w * scale;
    let height = rect.h * scale;
    let rad = (radius * scale).min(width * 0.5).min(height * 0.5);
    let ctrl = rad * 0.552_284_8;

    let mut pb = PathBuilder::new();
    pb.move_to(left + rad, top);
    pb.line_to(left + width - rad, top);
    pb.cubic_to(
        left + width - rad + ctrl,
        top,
        left + width,
        top + rad - ctrl,
        left + width,
        top + rad,
    );
    pb.line_to(left + width, top + height - rad);
    pb.cubic_to(
        left + width,
        top + height - rad + ctrl,
        left + width - rad + ctrl,
        top + height,
        left + width - rad,
        top + height,
    );
    pb.line_to(left + rad, top + height);
    pb.cubic_to(
        left + rad - ctrl,
        top + height,
        left,
        top + height - rad + ctrl,
        left,
        top + height - rad,
    );
    pb.line_to(left, top + rad);
    pb.cubic_to(
        left,
        top + rad - ctrl,
        left + rad - ctrl,
        top,
        left + rad,
        top,
    );
    pb.close();
    pb.finish()
}

fn draw_focus_ring(pixmap: &mut Pixmap, rect: RectF, radius: f32, scale: f32) {
    let expanded = RectF::new(rect.x - 3.0, rect.y - 3.0, rect.w + 6.0, rect.h + 6.0);
    if let Some(path) = rounded_rect_path(expanded, radius + 3.0, scale) {
        let mut paint = Paint::default();
        paint.set_color(Color::from_rgba8(143, 222, 255, 245));
        paint.anti_alias = true;
        let stroke = Stroke {
            width: 2.0 * scale,
            ..Stroke::default()
        };
        pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
    }
}
