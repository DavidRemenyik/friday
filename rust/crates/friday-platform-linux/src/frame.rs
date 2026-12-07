use std::io::BufRead;

use friday_platform::{Display, Frame, PlatformError};
use png::ColorType::{Grayscale, GrayscaleAlpha, Indexed, Rgb, Rgba};

use crate::invalid;

pub(super) const WHAT: &str = "capture";

const FORMAT_RGB32: u32 = 4;
const FORMAT_ARGB32: u32 = 5;
const FORMAT_ARGB32_PREMULTIPLIED: u32 = 6;
const FORMAT_RGB888: u32 = 13;
const FORMAT_RGBX8888: u32 = 16;
const FORMAT_RGBA8888: u32 = 17;
const FORMAT_RGBA8888_PREMULTIPLIED: u32 = 18;
const FORMAT_BGR888: u32 = 29;

pub(super) struct RawImage {
    pub(super) width: u32,
    pub(super) height: u32,
    pub(super) stride: u32,
    pub(super) format: u32,
}

pub(super) fn png(
    data: impl BufRead + std::io::Seek,
    display: &Display,
) -> Result<Frame, PlatformError> {
    let mut decoder = png::Decoder::new(data);
    decoder.set_transformations(png::Transformations::normalize_to_color8());
    let mut reader = decoder
        .read_info()
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    let size = reader
        .output_buffer_size()
        .ok_or_else(|| invalid(WHAT, "invalid image size"))?;
    let mut bytes = vec![0; size];
    let info = reader
        .next_frame(&mut bytes)
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    bytes.truncate(info.buffer_size());
    let rgba = match info.color_type {
        Rgba => bytes,
        Rgb => bytes
            .chunks_exact(3)
            .flat_map(|chunk| match chunk {
                &[r, g, b] => [r, g, b, 255],
                _ => [0, 0, 0, 255],
            })
            .collect(),
        Grayscale | GrayscaleAlpha | Indexed => return Err(invalid(WHAT, "expected a color PNG")),
    };
    Ok(Frame {
        display: display.id,
        bounds: display.bounds,
        width: info.width,
        height: info.height,
        rgba,
    })
}

pub(super) fn qimage_raw(
    raw: &[u8],
    meta: &RawImage,
    display: &Display,
) -> Result<Frame, PlatformError> {
    let width = usize::try_from(meta.width).map_err(|error| PlatformError::failed(WHAT, error))?;
    let height =
        usize::try_from(meta.height).map_err(|error| PlatformError::failed(WHAT, error))?;
    let stride =
        usize::try_from(meta.stride).map_err(|error| PlatformError::failed(WHAT, error))?;
    let bpp: usize = match meta.format {
        FORMAT_RGB32
        | FORMAT_ARGB32
        | FORMAT_ARGB32_PREMULTIPLIED
        | FORMAT_RGBX8888
        | FORMAT_RGBA8888
        | FORMAT_RGBA8888_PREMULTIPLIED => 4,
        FORMAT_RGB888 | FORMAT_BGR888 => 3,
        _ => return Err(invalid(WHAT, "unsupported QImage pixel format")),
    };
    let row_bytes = width
        .checked_mul(bpp)
        .ok_or_else(|| invalid(WHAT, "image row overflow"))?;
    if stride < row_bytes {
        return Err(invalid(WHAT, "image stride smaller than row width"));
    }
    let min_bytes = height
        .checked_mul(stride)
        .ok_or_else(|| invalid(WHAT, "image size overflow"))?;
    if raw.len() < min_bytes {
        return Err(invalid(WHAT, "truncated raw screenshot buffer"));
    }
    let out_bytes = width
        .checked_mul(height)
        .and_then(|pixels| pixels.checked_mul(4))
        .ok_or_else(|| invalid(WHAT, "RGBA buffer overflow"))?;
    let mut rgba = Vec::with_capacity(out_bytes);
    for row in raw.chunks_exact(stride).take(height) {
        let Some(pixels) = row.get(..row_bytes) else {
            return Err(invalid(WHAT, "truncated screenshot row"));
        };
        convert_row(pixels, meta.format, &mut rgba);
    }
    Ok(Frame {
        display: display.id,
        bounds: display.bounds,
        width: meta.width,
        height: meta.height,
        rgba,
    })
}

fn convert_row(pixels: &[u8], format: u32, out: &mut Vec<u8>) {
    match format {
        FORMAT_RGB32 => {
            for chunk in pixels.chunks_exact(4) {
                if let &[b0, b1, b2, b3] = chunk {
                    let [_, r, g, b] = u32::from_ne_bytes([b0, b1, b2, b3]).to_be_bytes();
                    out.extend_from_slice(&[r, g, b, 255]);
                }
            }
        }
        FORMAT_ARGB32 | FORMAT_ARGB32_PREMULTIPLIED => {
            let premul = format == FORMAT_ARGB32_PREMULTIPLIED;
            for chunk in pixels.chunks_exact(4) {
                if let &[b0, b1, b2, b3] = chunk {
                    let [a, r, g, b] = u32::from_ne_bytes([b0, b1, b2, b3]).to_be_bytes();
                    let (r, g, b) = if premul {
                        unpremultiply(r, g, b, a)
                    } else {
                        (r, g, b)
                    };
                    out.extend_from_slice(&[r, g, b, a]);
                }
            }
        }
        FORMAT_RGB888 => {
            for chunk in pixels.chunks_exact(3) {
                if let &[r, g, b] = chunk {
                    out.extend_from_slice(&[r, g, b, 255]);
                }
            }
        }
        FORMAT_RGBX8888 => {
            for chunk in pixels.chunks_exact(4) {
                if let &[r, g, b, _] = chunk {
                    out.extend_from_slice(&[r, g, b, 255]);
                }
            }
        }
        FORMAT_RGBA8888 | FORMAT_RGBA8888_PREMULTIPLIED => {
            let premul = format == FORMAT_RGBA8888_PREMULTIPLIED;
            for chunk in pixels.chunks_exact(4) {
                if let &[r, g, b, a] = chunk {
                    let (r, g, b) = if premul {
                        unpremultiply(r, g, b, a)
                    } else {
                        (r, g, b)
                    };
                    out.extend_from_slice(&[r, g, b, a]);
                }
            }
        }
        FORMAT_BGR888 => {
            for chunk in pixels.chunks_exact(3) {
                if let &[b, g, r] = chunk {
                    out.extend_from_slice(&[r, g, b, 255]);
                }
            }
        }
        _ => {}
    }
}

fn unpremultiply(r: u8, g: u8, b: u8, a: u8) -> (u8, u8, u8) {
    if a == 0 || a == 255 {
        return (r, g, b);
    }
    let scale = |channel: u8| {
        let wide = (u16::from(channel) * 255 + u16::from(a) / 2) / u16::from(a);
        u8::try_from(wide.min(255)).unwrap_or(255)
    };
    (scale(r), scale(g), scale(b))
}
