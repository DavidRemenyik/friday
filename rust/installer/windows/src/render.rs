use crate::face::FacePose;
use crate::render_controls::{
    draw_close_button, draw_primary_button, draw_progress_bar, rounded_rect_path,
};
use crate::render_face::draw_face;
use crate::text::{FontSet, TextStyle};
use crate::ui_state::{FACE_RECT, LOGICAL_HEIGHT, LOGICAL_WIDTH, RectF, UiModel, UiPhase};
use tiny_skia::{
    Color, FillRule, GradientStop, Paint, Path, Pixmap, Point, RadialGradient, SpreadMode, Stroke,
    Transform,
};

const CARD_RADIUS: f32 = 22.0;

pub fn render_frame(
    pixmap: &mut Pixmap,
    fonts: &FontSet,
    ui: &UiModel,
    pose: &FacePose,
    scale: f32,
) {
    pixmap.fill(Color::TRANSPARENT);

    let card = RectF::new(1.0, 1.0, LOGICAL_WIDTH - 2.0, LOGICAL_HEIGHT - 2.0);
    if let Some(card_path) = rounded_rect_path(card, CARD_RADIUS, scale) {
        let mut bg = Paint::default();
        bg.set_color(Color::BLACK);
        bg.anti_alias = true;
        pixmap.fill_path(
            &card_path,
            &bg,
            FillRule::Winding,
            Transform::identity(),
            None,
        );

        draw_phase_glow(pixmap, &card_path, &ui.phase, scale);

        let mut rim = Paint::default();
        rim.set_color(Color::from_rgba8(255, 255, 255, 42));
        rim.anti_alias = true;
        let stroke = Stroke {
            width: scale.max(1.0),
            ..Stroke::default()
        };
        pixmap.stroke_path(&card_path, &rim, &stroke, Transform::identity(), None);
    }

    draw_close_button(pixmap, ui, scale);
    draw_face(pixmap, pose, FACE_RECT, scale);
    draw_copy_and_controls(pixmap, fonts, ui, scale);
}

fn draw_phase_glow(pixmap: &mut Pixmap, card_path: &Path, phase: &UiPhase, scale: f32) {
    let (r, g, b, alpha) = match phase {
        UiPhase::Waking => (179_u8, 224_u8, 255_u8, 26_u8),
        UiPhase::Idle { .. } | UiPhase::Installing { .. } => (56, 189, 247, 28),
        UiPhase::Finished { .. } => (64, 214, 122, 34),
        UiPhase::Failed { .. } => (245, 71, 92, 44),
    };
    let center = Point::from_xy(LOGICAL_WIDTH * 0.5 * scale, 108.0 * scale);
    let radius = 190.0 * scale;
    let stops = vec![
        GradientStop::new(0.0, Color::from_rgba8(r, g, b, alpha)),
        GradientStop::new(1.0, Color::from_rgba8(r, g, b, 0)),
    ];
    if let Some(shader) = RadialGradient::new(
        center,
        0.0,
        center,
        radius,
        stops,
        SpreadMode::Pad,
        Transform::identity(),
    ) {
        let paint = Paint {
            shader,
            anti_alias: true,
            ..Paint::default()
        };
        pixmap.fill_path(
            card_path,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
    }
}

fn draw_copy_and_controls(pixmap: &mut Pixmap, fonts: &FontSet, ui: &UiModel, scale: f32) {
    let center_x = LOGICAL_WIDTH * 0.5 * scale;
    let title = TextStyle {
        px: 22.0 * scale,
        bold: true,
        color: Color::from_rgba8(255, 255, 255, 245),
    };
    let subtitle = TextStyle {
        px: 13.0 * scale,
        bold: false,
        color: Color::from_rgba8(255, 255, 255, 175),
    };

    match &ui.phase {
        UiPhase::Waking => {
            fonts.draw_centered(pixmap, "Friday", center_x, 184.0 * scale, title);
        }
        UiPhase::Idle { is_upgrade } => {
            fonts.draw_centered(pixmap, "Friday", center_x, 180.0 * scale, title);
            let sub = if *is_upgrade {
                "Ready to update your copy"
            } else {
                "Ready to install for your account"
            };
            fonts.draw_centered(pixmap, sub, center_x, 204.0 * scale, subtitle);
            draw_primary_button(pixmap, fonts, ui, scale);
        }
        UiPhase::Installing { progress, status } => {
            fonts.draw_centered(pixmap, "Friday", center_x, 180.0 * scale, title);
            fonts.draw_centered(pixmap, status, center_x, 214.0 * scale, subtitle);
            draw_progress_bar(pixmap, *progress, scale);
        }
        UiPhase::Finished { status } => {
            fonts.draw_centered(pixmap, "Friday", center_x, 186.0 * scale, title);
            let ok_style = TextStyle {
                px: 14.0 * scale,
                bold: false,
                color: Color::from_rgba8(64, 214, 122, 245),
            };
            fonts.draw_centered(pixmap, status, center_x, 218.0 * scale, ok_style);
        }
        UiPhase::Failed { reason } => {
            draw_failed_copy(pixmap, fonts, reason, center_x, scale);
            draw_primary_button(pixmap, fonts, ui, scale);
        }
    }
}

fn draw_failed_copy(pixmap: &mut Pixmap, fonts: &FontSet, reason: &str, center_x: f32, scale: f32) {
    let err_title = TextStyle {
        px: 17.0 * scale,
        bold: true,
        color: Color::from_rgba8(255, 143, 153, 245),
    };
    let err_body = TextStyle {
        px: 12.5 * scale,
        bold: false,
        color: Color::from_rgba8(255, 255, 255, 185),
    };
    fonts.draw_centered(
        pixmap,
        "Setup could not finish",
        center_x,
        172.0 * scale,
        err_title,
    );
    fonts.draw_wrapped_centered(
        pixmap,
        reason,
        center_x,
        194.0 * scale,
        (LOGICAL_WIDTH - 72.0) * scale,
        err_body,
    );
}
