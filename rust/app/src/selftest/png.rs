use std::fs;
use std::path::Path;

fn crc32(data: &[u8]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    for &byte in data {
        crc ^= u32::from(byte);
        for _ in 0..8 {
            crc = if crc & 1 != 0 {
                (crc >> 1) ^ 0xEDB8_8320
            } else {
                crc >> 1
            };
        }
    }
    !crc
}

fn adler32(data: &[u8]) -> u32 {
    let mut a = 1u32;
    let mut b = 0u32;
    for &byte in data {
        a = (a + u32::from(byte)) % 65_521;
        b = (b + a) % 65_521;
    }
    (b << 16) | a
}

fn push_chunk(out: &mut Vec<u8>, tag: [u8; 4], body: &[u8]) -> Result<(), String> {
    let len = u32::try_from(body.len()).map_err(|_| "png chunk too large".to_owned())?;
    out.extend_from_slice(&len.to_be_bytes());
    let crc_start = out.len();
    out.extend_from_slice(&tag);
    out.extend_from_slice(body);
    let crc = crc32(out.get(crc_start..).unwrap_or_default());
    out.extend_from_slice(&crc.to_be_bytes());
    Ok(())
}

fn zlib_stored(raw: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(raw.len() + (raw.len() / 65_535 + 1) * 5 + 6);
    out.push(0x78);
    out.push(0x01);
    let mut offset = 0usize;
    while offset < raw.len() || offset == 0 {
        let remaining = raw.len().saturating_sub(offset);
        let block_len = remaining.min(65_535);
        let is_final = offset.saturating_add(block_len) >= raw.len();
        out.push(u8::from(is_final));
        let len_u16 = u16::try_from(block_len).unwrap_or(u16::MAX);
        out.extend_from_slice(&len_u16.to_le_bytes());
        out.extend_from_slice(&(!len_u16).to_le_bytes());
        if let Some(slice) = raw.get(offset..offset.saturating_add(block_len)) {
            out.extend_from_slice(slice);
        }
        offset = offset.saturating_add(block_len);
        if is_final {
            break;
        }
    }
    out.extend_from_slice(&adler32(raw).to_be_bytes());
    out
}

pub(super) fn write_rgba_png(
    path: &Path,
    width: u32,
    height: u32,
    rgba: &[u8],
) -> Result<(), String> {
    let row_bytes = usize::try_from(width)
        .ok()
        .and_then(|w| w.checked_mul(4))
        .ok_or_else(|| "png width overflow".to_owned())?;
    let height_usize = usize::try_from(height).map_err(|_| "png height overflow".to_owned())?;
    let expected = row_bytes
        .checked_mul(height_usize)
        .ok_or_else(|| "png size overflow".to_owned())?;
    if rgba.len() < expected {
        return Err("rgba buffer shorter than frame dimensions".to_owned());
    }

    let mut raw = Vec::with_capacity(expected.saturating_add(height_usize));
    for y in 0..height_usize {
        raw.push(0);
        let start = y.saturating_mul(row_bytes);
        if let Some(row) = rgba.get(start..start.saturating_add(row_bytes)) {
            raw.extend_from_slice(row);
        }
    }

    let mut png = Vec::new();
    png.extend_from_slice(b"\x89PNG\r\n\x1a\n");
    let mut ihdr = Vec::with_capacity(13);
    ihdr.extend_from_slice(&width.to_be_bytes());
    ihdr.extend_from_slice(&height.to_be_bytes());
    ihdr.extend_from_slice(&[8, 6, 0, 0, 0]);
    push_chunk(&mut png, *b"IHDR", &ihdr)?;
    let idat = zlib_stored(&raw);
    push_chunk(&mut png, *b"IDAT", &idat)?;
    push_chunk(&mut png, *b"IEND", &[])?;

    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("create screenshot dir: {e}"))?;
    }
    fs::write(path, png).map_err(|e| format!("write png {}: {e}", path.display()))
}

pub(super) fn crop_rgba(
    rgba: &[u8],
    src_w: u32,
    src_h: u32,
    x: u32,
    y: u32,
    w: u32,
    h: u32,
) -> (u32, u32, Vec<u8>) {
    let cx = x.min(src_w);
    let cy = y.min(src_h);
    let cw = w.min(src_w.saturating_sub(cx));
    let ch = h.min(src_h.saturating_sub(cy));
    let mut out = Vec::with_capacity(
        usize::try_from(cw)
            .unwrap_or(0)
            .saturating_mul(usize::try_from(ch).unwrap_or(0))
            .saturating_mul(4),
    );
    let sw = usize::try_from(src_w).unwrap_or(0);
    let sx = usize::try_from(cx).unwrap_or(0);
    let copy_bytes = usize::try_from(cw).unwrap_or(0).saturating_mul(4);
    for row in 0..usize::try_from(ch).unwrap_or(0) {
        let src_row = usize::try_from(cy).unwrap_or(0).saturating_add(row);
        let start = src_row
            .saturating_mul(sw)
            .saturating_add(sx)
            .saturating_mul(4);
        if let Some(slice) = rgba.get(start..start.saturating_add(copy_bytes)) {
            out.extend_from_slice(slice);
        }
    }
    (cw, ch, out)
}

pub(super) fn fnv1a_rgba(width: u32, height: u32, rgba: &[u8]) -> u64 {
    let mut hash = 0xcbf2_9ce4_8422_2325u64;
    for byte in width
        .to_le_bytes()
        .into_iter()
        .chain(height.to_le_bytes())
        .chain(rgba.iter().copied())
    {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    hash
}
