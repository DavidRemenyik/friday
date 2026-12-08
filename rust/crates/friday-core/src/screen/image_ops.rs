use std::io::Cursor;

use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::PngEncoder;
use image::imageops::{FilterType, resize};
use image::{ColorType, DynamicImage, ImageEncoder, ImageReader, RgbImage, RgbaImage};

use crate::FridayError;

pub fn encode_jpeg(
    rgba: &[u8],
    width: u32,
    height: u32,
    quality: u8,
) -> Result<Vec<u8>, FridayError> {
    let img = RgbaImage::from_raw(width, height, rgba.to_vec())
        .ok_or_else(|| FridayError::new("invalid RGBA buffer dimensions for JPEG"))?;
    let rgb = DynamicImage::ImageRgba8(img).to_rgb8();
    let mut out = Vec::new();
    let mut writer = JpegEncoder::new_with_quality(&mut out, quality.clamp(1, 100));
    writer
        .encode(rgb.as_raw(), width, height, ColorType::Rgb8.into())
        .map_err(|err| FridayError::new(format!("encode JPEG failed: {err}")))?;
    Ok(out)
}

pub fn encode_png(rgba: &[u8], width: u32, height: u32) -> Result<Vec<u8>, FridayError> {
    let mut out = Vec::new();
    let writer = PngEncoder::new(&mut out);
    writer
        .write_image(rgba, width, height, ColorType::Rgba8.into())
        .map_err(|err| FridayError::new(format!("encode PNG failed: {err}")))?;
    Ok(out)
}

pub fn decode_rgba(bytes: &[u8]) -> Result<(u32, u32, Vec<u8>), FridayError> {
    let reader = ImageReader::new(Cursor::new(bytes))
        .with_guessed_format()
        .map_err(|err| FridayError::new(format!("guess image format failed: {err}")))?;
    let img = reader
        .decode()
        .map_err(|err| FridayError::new(format!("decode image failed: {err}")))?
        .to_rgba8();
    let (w, h) = img.dimensions();
    Ok((w, h, img.into_raw()))
}

pub fn resize_rgba(rgba: &[u8], width: u32, height: u32, max_width: u32) -> (u32, u32, Vec<u8>) {
    if width == 0 || height == 0 || max_width == 0 || width <= max_width {
        return (width, height, rgba.to_vec());
    }
    let new_h = u32::try_from((u64::from(height) * u64::from(max_width)) / u64::from(width))
        .unwrap_or(1)
        .max(1);
    let sw = usize::try_from(width).unwrap_or(1);
    let sh = usize::try_from(height).unwrap_or(1);
    let dw = usize::try_from(max_width).unwrap_or(1);
    let dh = usize::try_from(new_h).unwrap_or(1);
    let mut out = vec![0u8; dw.saturating_mul(dh).saturating_mul(4)];
    for dy in 0..dh {
        let sy = (dy * sh) / dh;
        let src_row = sy * sw;
        let dst_row = dy * dw;
        for dx in 0..dw {
            let sx = (dx * sw) / dw;
            let s_idx = (src_row + sx).saturating_mul(4);
            let d_idx = (dst_row + dx).saturating_mul(4);
            if let (Some(src), Some(dst)) =
                (rgba.get(s_idx..s_idx + 4), out.get_mut(d_idx..d_idx + 4))
            {
                dst.copy_from_slice(src);
            }
        }
    }
    (max_width, new_h, out)
}

pub fn square_pad_jpeg(
    source_bytes: &[u8],
    canvas_w: u32,
    canvas_h: u32,
    grid: u32,
) -> Result<Vec<u8>, FridayError> {
    let (w, h, rgba) = decode_rgba(source_bytes)?;
    let img = RgbaImage::from_raw(w, h, rgba)
        .ok_or_else(|| FridayError::new("invalid decoded screen image"))?;
    let draw_w = canvas_w.min(grid).max(1);
    let draw_h = canvas_h.min(grid).max(1);
    let scaled =
        DynamicImage::ImageRgba8(resize(&img, draw_w, draw_h, FilterType::Nearest)).to_rgb8();
    let mut square = RgbImage::new(grid, grid);
    for y in 0..draw_h {
        for x in 0..draw_w {
            square.put_pixel(x, y, *scaled.get_pixel(x, y));
        }
    }
    let mut out = Vec::new();
    let mut writer = JpegEncoder::new_with_quality(&mut out, 80);
    writer
        .encode(square.as_raw(), grid, grid, ColorType::Rgb8.into())
        .map_err(|err| FridayError::new(format!("encode padded JPEG failed: {err}")))?;
    Ok(out)
}

pub fn brightness_grid(rgba: &[u8], width: u32, height: u32) -> (u32, u32, Vec<u8>) {
    const COLS: u32 = 64;
    const ROWS: u32 = 40;
    (
        COLS,
        ROWS,
        box_downsample_luma(rgba, width, height, COLS, ROWS, false),
    )
}

pub fn thumbnail_gray(rgba: &[u8], width: u32, height: u32, max_width: u32) -> Vec<u8> {
    if width == 0 || height == 0 || max_width == 0 {
        return Vec::new();
    }
    let dst_w = width.min(max_width).max(1);
    let dst_h = u32::try_from((u64::from(height) * u64::from(dst_w)) / u64::from(width))
        .unwrap_or(1)
        .max(1);
    box_downsample_luma(rgba, width, height, dst_w, dst_h, false)
}

pub fn fraction_changed(a: &[u8], b: &[u8]) -> f64 {
    if a.len() != b.len() || a.is_empty() {
        return 1.0;
    }
    let diff = a
        .iter()
        .zip(b.iter())
        .filter(|(x, y)| i16::from(**x).abs_diff(i16::from(**y)) > 24)
        .count();
    #[expect(
        clippy::cast_precision_loss,
        reason = "thumbnail pixel counts fit accurately in f64"
    )]
    {
        diff as f64 / a.len() as f64
    }
}

pub fn image_distance(a_bytes: &[u8], b_bytes: Option<&[u8]>) -> f64 {
    const W: u32 = 160;
    const H: u32 = 100;
    let to_grid = |bytes: &[u8]| -> Option<Vec<u8>> {
        let (w, h, rgba) = decode_rgba(bytes).ok()?;
        Some(box_downsample_luma(&rgba, w, h, W, H, true))
    };
    let Some(first) = to_grid(a_bytes) else {
        return if b_bytes.is_none() { 0.0 } else { 1.0 };
    };
    let second = match b_bytes {
        Some(bytes) => match to_grid(bytes) {
            Some(grid) => grid,
            None => return 1.0,
        },
        None => vec![128u8; (W * H) as usize],
    };
    fraction_changed(&first, &second)
}

fn box_downsample_luma(
    rgba: &[u8],
    src_w: u32,
    src_h: u32,
    dst_w: u32,
    dst_h: u32,
    composite_gray: bool,
) -> Vec<u8> {
    let total = usize::try_from(dst_w.saturating_mul(dst_h)).unwrap_or(0);
    if total == 0 || src_w == 0 || src_h == 0 {
        return vec![0u8; total];
    }
    let mut sums = vec![0u64; total];
    let mut counts = vec![0u32; total];
    let sw = usize::try_from(src_w).unwrap_or(1);
    let sh = usize::try_from(src_h).unwrap_or(1);
    let dw = usize::try_from(dst_w).unwrap_or(1);
    let dh = usize::try_from(dst_h).unwrap_or(1);
    for y in 0..sh {
        let dy = (y * dh) / sh;
        let row_dst = dy * dw;
        let row_src = y * sw;
        for x in 0..sw {
            let idx = (row_src + x).saturating_mul(4);
            let Some(&[r, g, b, a]) = rgba.get(idx..idx + 4) else {
                continue;
            };
            let (cr, cg, cb) = if composite_gray && a < 255 {
                let al = u16::from(a);
                let inv = 255 - al;
                (
                    (u16::from(r) * al + 128 * inv) / 255,
                    (u16::from(g) * al + 128 * inv) / 255,
                    (u16::from(b) * al + 128 * inv) / 255,
                )
            } else {
                (u16::from(r), u16::from(g), u16::from(b))
            };
            let luma = u64::from((cr * 77 + cg * 150 + cb * 29) >> 8);
            let bucket = row_dst + (x * dw) / sw;
            if let (Some(sum), Some(cnt)) = (sums.get_mut(bucket), counts.get_mut(bucket)) {
                *sum += luma;
                *cnt += 1;
            }
        }
    }
    sums.into_iter()
        .zip(counts)
        .map(|(s, c)| {
            if c == 0 {
                0
            } else {
                u8::try_from(s / u64::from(c)).unwrap_or(255)
            }
        })
        .collect()
}
