use fontdue::{Font, FontSettings};
use std::fs;
use tiny_skia::{Color, Pixmap};

#[derive(Debug, Clone, Copy)]
pub struct TextStyle {
    pub px: f32,
    pub bold: bool,
    pub color: Color,
}

#[derive(Debug)]
pub struct FontSet {
    regular: Option<Font>,
    semibold: Option<Font>,
}

impl FontSet {
    pub fn load_system() -> Self {
        let regular = load_first(&[
            r"C:\Windows\Fonts\segoeui.ttf",
            r"C:\Windows\Fonts\arial.ttf",
            "/System/Library/Fonts/SFNS.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        ]);
        let semibold = load_first(&[
            r"C:\Windows\Fonts\seguisb.ttf",
            r"C:\Windows\Fonts\segoeuib.ttf",
            r"C:\Windows\Fonts\arialbd.ttf",
        ]);
        Self { regular, semibold }
    }

    pub fn draw_centered(
        &self,
        pixmap: &mut Pixmap,
        text: &str,
        center_x: f32,
        baseline_y: f32,
        style: TextStyle,
    ) {
        let Some(font) = self.pick(style.bold) else {
            return;
        };
        let width = measure_line(font, text, style.px);
        let start_x = center_x - width * 0.5;
        draw_line(pixmap, font, text, start_x, baseline_y, style);
    }

    pub fn draw_wrapped_centered(
        &self,
        pixmap: &mut Pixmap,
        text: &str,
        center_x: f32,
        first_baseline_y: f32,
        max_width: f32,
        style: TextStyle,
    ) {
        let Some(font) = self.pick(style.bold) else {
            return;
        };
        let lines = wrap_lines(font, text, style.px, max_width);
        let step = style.px * 1.38;
        for (idx, line) in lines.iter().take(3).enumerate() {
            let y = first_baseline_y + f32::from(u16::try_from(idx).unwrap_or(0)) * step;
            let width = measure_line(font, line, style.px);
            draw_line(pixmap, font, line, center_x - width * 0.5, y, style);
        }
    }

    fn pick(&self, bold: bool) -> Option<&Font> {
        if bold {
            self.semibold.as_ref().or(self.regular.as_ref())
        } else {
            self.regular.as_ref().or(self.semibold.as_ref())
        }
    }
}

fn load_first(paths: &[&str]) -> Option<Font> {
    for path in paths {
        if let Ok(bytes) = fs::read(path)
            && let Ok(font) = Font::from_bytes(bytes, FontSettings::default())
        {
            return Some(font);
        }
    }
    None
}

fn measure_line(font: &Font, text: &str, px: f32) -> f32 {
    text.chars()
        .map(|ch| font.metrics(ch, px).advance_width)
        .sum()
}

fn wrap_lines(font: &Font, text: &str, px: f32, max_width: f32) -> Vec<String> {
    let mut lines = Vec::new();
    let mut current = String::new();
    for word in text.split_whitespace() {
        let candidate = if current.is_empty() {
            word.to_owned()
        } else {
            format!("{current} {word}")
        };
        if !current.is_empty() && measure_line(font, &candidate, px) > max_width {
            lines.push(current);
            current = String::new();
            word.clone_into(&mut current);
        } else {
            current = candidate;
        }
    }
    if !current.is_empty() {
        lines.push(current);
    }
    lines
}

fn draw_line(
    pixmap: &mut Pixmap,
    font: &Font,
    text: &str,
    start_x: f32,
    baseline_y: f32,
    style: TextStyle,
) {
    let mut pen_x = start_x;
    for ch in text.chars() {
        let (metrics, bitmap) = font.rasterize(ch, style.px);
        if metrics.width > 0 && metrics.height > 0 {
            let gx = round_to_i32(pen_x) + metrics.xmin;
            let gy = round_to_i32(baseline_y)
                - i32::try_from(metrics.height).unwrap_or(0)
                - metrics.ymin;
            blit_alpha_mask(
                pixmap,
                gx,
                gy,
                metrics.width,
                metrics.height,
                &bitmap,
                style.color,
            );
        }
        pen_x += metrics.advance_width;
    }
}

fn blit_alpha_mask(
    pixmap: &mut Pixmap,
    dst_x: i32,
    dst_y: i32,
    mask_w: usize,
    mask_h: usize,
    mask: &[u8],
    color: Color,
) {
    let pw = i32::try_from(pixmap.width()).unwrap_or(0);
    let ph = i32::try_from(pixmap.height()).unwrap_or(0);
    let pw_usize = usize::try_from(pw).unwrap_or(0);
    let data = pixmap.data_mut();

    let src_r = color.red();
    let src_g = color.green();
    let src_b = color.blue();
    let src_a = color.alpha();

    for row in 0..mask_h {
        let py = dst_y + i32::try_from(row).unwrap_or(0);
        if py < 0 || py >= ph {
            continue;
        }
        let py_u = usize::try_from(py).unwrap_or(0);
        for col in 0..mask_w {
            let px = dst_x + i32::try_from(col).unwrap_or(0);
            if px < 0 || px >= pw {
                continue;
            }
            let Some(&cov) = mask.get(row * mask_w + col) else {
                continue;
            };
            if cov == 0 {
                continue;
            }
            let alpha = (f32::from(cov) / 255.0) * src_a;
            let inv = 1.0 - alpha;
            let idx = (py_u * pw_usize + usize::try_from(px).unwrap_or(0)) * 4;
            let Some([dr, dg, db, da]) = data.get_mut(idx..idx + 4) else {
                continue;
            };
            let dst_r = f32::from(*dr) / 255.0;
            let dst_g = f32::from(*dg) / 255.0;
            let dst_b = f32::from(*db) / 255.0;
            let dst_a = f32::from(*da) / 255.0;

            *dr = to_u8((src_r * alpha + dst_r * inv).clamp(0.0, 1.0));
            *dg = to_u8((src_g * alpha + dst_g * inv).clamp(0.0, 1.0));
            *db = to_u8((src_b * alpha + dst_b * inv).clamp(0.0, 1.0));
            *da = to_u8((alpha + dst_a * inv).clamp(0.0, 1.0));
        }
    }
}

fn round_to_i32(v: f32) -> i32 {
    #[expect(
        clippy::cast_possible_truncation,
        reason = "screen coordinates fit in i32"
    )]
    {
        v.round() as i32
    }
}

fn to_u8(v: f32) -> u8 {
    #[expect(
        clippy::cast_possible_truncation,
        clippy::cast_sign_loss,
        reason = "v is clamped to 0.0..=1.0 before scaling by 255"
    )]
    {
        (v.clamp(0.0, 1.0) * 255.0).round() as u8
    }
}
