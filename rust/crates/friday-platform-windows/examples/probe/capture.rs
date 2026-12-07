use std::fs::File;

use friday_platform::{CaptureRequest, Frame, Screen};
use friday_platform_windows::WindowsScreen;
use num_traits::ToPrimitive;

use super::{Result, display_for, failed, fixture, retry};

pub(super) fn capture(target: fixture::Target) -> Result<String> {
    let display = display_for(target.point)?;
    let x = (f64::from(target.point.x) - display.bounds.x)
        .to_u32()
        .ok_or_else(|| failed("capture x"))?;
    let y = (f64::from(target.point.y) - display.bounds.y)
        .to_u32()
        .ok_or_else(|| failed("capture y"))?;
    let frame = retry(
        || {
            target.foreground()?;
            let frame = WindowsScreen.capture(CaptureRequest {
                display: Some(display.id),
                cursor: false,
            })?;
            Ok((pixel(&frame, x, y)? == fixture::COLOR).then_some(frame))
        },
        "fixture pixel did not match RGB(27,149,203)",
    )?;
    let x0 = x.checked_sub(32).ok_or_else(|| failed("fixture crop x"))?;
    let y0 = y.checked_sub(32).ok_or_else(|| failed("fixture crop y"))?;
    let mut crop = Vec::with_capacity(64 * 64 * 4);
    for row in y0..y0 + 64 {
        for column in x0..x0 + 64 {
            let value = pixel(&frame, column, row)?;
            if value != fixture::COLOR {
                return Err(failed("fixture crop contains unexpected pixels"));
            }
            crop.extend_from_slice(value);
        }
    }
    let destination = File::create("capture.png").map_err(failed)?;
    let mut encoder = png::Encoder::new(destination, 64, 64);
    encoder.set_color(png::ColorType::Rgba);
    let mut writer = encoder.write_header().map_err(failed)?;
    writer.write_image_data(&crop).map_err(failed)?;
    writer.finish().map_err(failed)?;
    Ok(format!(
        "{}x{} frame, pixel ({x},{y}) = {:?}, fixture-only capture.png",
        frame.width,
        frame.height,
        fixture::COLOR
    ))
}

fn pixel(frame: &Frame, x: u32, y: u32) -> Result<&[u8]> {
    if x >= frame.width || y >= frame.height {
        return Err(failed("fixture point outside frame"));
    }
    let offset =
        usize::try_from(u64::from(y) * u64::from(frame.width) + u64::from(x)).map_err(failed)?;
    frame
        .rgba
        .chunks_exact(4)
        .nth(offset)
        .ok_or_else(|| failed("short RGBA frame"))
}
