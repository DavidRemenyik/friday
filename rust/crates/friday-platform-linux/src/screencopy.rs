use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::os::fd::AsFd;

use friday_platform::{Display, Frame, PlatformError};
use rustix::fs::{MemfdFlags, ftruncate, memfd_create};
use wayland_client::globals::{GlobalListContents, registry_queue_init};
use wayland_client::protocol::{wl_buffer, wl_output, wl_registry, wl_shm, wl_shm_pool};
use wayland_client::{Connection, Dispatch, QueueHandle, WEnum, delegate_noop};
use wayland_protocols_wlr::screencopy::v1::client::{
    zwlr_screencopy_frame_v1, zwlr_screencopy_manager_v1,
};

use crate::{frame, invalid};

#[derive(Default)]
struct CopyState {
    output: Option<wl_output::WlOutput>,
    buffer_info: Option<BufferInfo>,
    y_invert: bool,
    ready: bool,
    failed: bool,
}

#[derive(Clone, Copy)]
struct BufferInfo {
    format: wl_shm::Format,
    width: u32,
    height: u32,
    stride: u32,
}

pub(super) fn capture_output(display: &Display, cursor: bool) -> Result<Frame, PlatformError> {
    let conn =
        Connection::connect_to_env().map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    let (globals, mut queue) = registry_queue_init::<CopyState>(&conn)
        .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    let qh = queue.handle();

    let manager: zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1 = globals
        .bind(&qh, 1..=3, ())
        .map_err(|error| PlatformError::unsupported(frame::WHAT, error.to_string()))?;
    let shm: wl_shm::WlShm = globals
        .bind(&qh, 1..=1, ())
        .map_err(|error| PlatformError::unsupported(frame::WHAT, error.to_string()))?;

    let mut state = CopyState::default();
    for global in globals.contents().clone_list() {
        if global.interface == "wl_output" && global.name == display.id.0 {
            let output = globals
                .registry()
                .bind(global.name, global.version.min(4), &qh, ());
            state.output = Some(output);
            break;
        }
    }
    let output = state
        .output
        .clone()
        .ok_or_else(|| invalid(frame::WHAT, "target Wayland output vanished"))?;

    let frame_obj = manager.capture_output(i32::from(cursor), &output, &qh, ());
    queue
        .roundtrip(&mut state)
        .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    while state.buffer_info.is_none() && !state.failed {
        queue
            .blocking_dispatch(&mut state)
            .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    }
    if state.failed {
        frame_obj.destroy();
        return Err(invalid(frame::WHAT, "screencopy frame failed"));
    }
    let info = state
        .buffer_info
        .ok_or_else(|| invalid(frame::WHAT, "screencopy provided no SHM buffer info"))?;

    let byte_len = usize::try_from(info.stride)
        .ok()
        .and_then(|s| {
            usize::try_from(info.height)
                .ok()
                .and_then(|h| s.checked_mul(h))
        })
        .ok_or_else(|| invalid(frame::WHAT, "screencopy buffer size overflow"))?;
    let size_i32 =
        i32::try_from(byte_len).map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    let width_i32 =
        i32::try_from(info.width).map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    let height_i32 =
        i32::try_from(info.height).map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    let stride_i32 =
        i32::try_from(info.stride).map_err(|error| PlatformError::failed(frame::WHAT, error))?;

    let fd = memfd_create(c"friday-screencopy", MemfdFlags::CLOEXEC)
        .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    ftruncate(&fd, u64::try_from(byte_len).unwrap_or(0))
        .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    let pool = shm.create_pool(fd.as_fd(), size_i32, &qh, ());
    let buffer = pool.create_buffer(0, width_i32, height_i32, stride_i32, info.format, &qh, ());
    frame_obj.copy(&buffer);

    while !state.ready && !state.failed {
        queue
            .blocking_dispatch(&mut state)
            .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    }
    buffer.destroy();
    pool.destroy();
    frame_obj.destroy();
    let _flushed = queue.roundtrip(&mut state);
    if state.failed {
        return Err(invalid(frame::WHAT, "screencopy copy failed"));
    }

    let mut file = File::from(fd);
    file.seek(SeekFrom::Start(0))
        .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    let mut raw = vec![0u8; byte_len];
    file.read_exact(&mut raw)
        .map_err(|error| PlatformError::failed(frame::WHAT, error))?;

    decode_shm(&raw, info, state.y_invert, display)
}

fn decode_shm(
    raw: &[u8],
    info: BufferInfo,
    y_invert: bool,
    display: &Display,
) -> Result<Frame, PlatformError> {
    let width = usize::try_from(info.width).map_err(|e| PlatformError::failed(frame::WHAT, e))?;
    let height = usize::try_from(info.height).map_err(|e| PlatformError::failed(frame::WHAT, e))?;
    let stride = usize::try_from(info.stride).map_err(|e| PlatformError::failed(frame::WHAT, e))?;
    let bpp = match info.format {
        wl_shm::Format::Argb8888
        | wl_shm::Format::Xrgb8888
        | wl_shm::Format::Abgr8888
        | wl_shm::Format::Xbgr8888 => 4usize,
        wl_shm::Format::Rgb888 | wl_shm::Format::Bgr888 => 3usize,
        _ => return Err(invalid(frame::WHAT, "unsupported wl_shm pixel format")),
    };
    let row_bytes = width
        .checked_mul(bpp)
        .ok_or_else(|| invalid(frame::WHAT, "screencopy row overflow"))?;
    let mut rgba = Vec::with_capacity(
        width
            .checked_mul(height)
            .and_then(|p| p.checked_mul(4))
            .ok_or_else(|| invalid(frame::WHAT, "screencopy RGBA overflow"))?,
    );
    for out_y in 0..height {
        let src_y = if y_invert { height - 1 - out_y } else { out_y };
        let start = src_y
            .checked_mul(stride)
            .ok_or_else(|| invalid(frame::WHAT, "screencopy row index overflow"))?;
        let row = raw
            .get(start..start.saturating_add(row_bytes))
            .ok_or_else(|| invalid(frame::WHAT, "truncated screencopy row"))?;
        convert_shm_row(row, info.format, &mut rgba);
    }
    Ok(Frame {
        display: display.id,
        bounds: display.bounds,
        width: info.width,
        height: info.height,
        rgba,
    })
}

fn convert_shm_row(row: &[u8], format: wl_shm::Format, out: &mut Vec<u8>) {
    match format {
        wl_shm::Format::Argb8888 | wl_shm::Format::Xrgb8888 => {
            for px in row.chunks_exact(4) {
                if let &[b, g, r, _] = px {
                    out.extend_from_slice(&[r, g, b, 255]);
                }
            }
        }
        wl_shm::Format::Abgr8888 | wl_shm::Format::Xbgr8888 => {
            for px in row.chunks_exact(4) {
                if let &[r, g, b, _] = px {
                    out.extend_from_slice(&[r, g, b, 255]);
                }
            }
        }
        wl_shm::Format::Rgb888 => {
            for px in row.chunks_exact(3) {
                if let &[b, g, r] = px {
                    out.extend_from_slice(&[r, g, b, 255]);
                }
            }
        }
        wl_shm::Format::Bgr888 => {
            for px in row.chunks_exact(3) {
                if let &[r, g, b] = px {
                    out.extend_from_slice(&[r, g, b, 255]);
                }
            }
        }
        _ => {}
    }
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for CopyState {
    fn event(
        _: &mut Self,
        _: &wl_registry::WlRegistry,
        _: wl_registry::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

delegate_noop!(CopyState: ignore wl_output::WlOutput);
delegate_noop!(CopyState: ignore wl_shm::WlShm);
delegate_noop!(CopyState: ignore wl_shm_pool::WlShmPool);
delegate_noop!(CopyState: ignore wl_buffer::WlBuffer);
delegate_noop!(CopyState: ignore zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1);

impl Dispatch<zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1, ()> for CopyState {
    fn event(
        state: &mut Self,
        _: &zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1,
        event: zwlr_screencopy_frame_v1::Event,
        (): &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_screencopy_frame_v1::Event::Buffer {
                format: WEnum::Value(format),
                width,
                height,
                stride,
            } => {
                let supported = matches!(
                    format,
                    wl_shm::Format::Argb8888
                        | wl_shm::Format::Xrgb8888
                        | wl_shm::Format::Abgr8888
                        | wl_shm::Format::Xbgr8888
                        | wl_shm::Format::Rgb888
                        | wl_shm::Format::Bgr888
                );
                if supported && state.buffer_info.is_none() {
                    state.buffer_info = Some(BufferInfo {
                        format,
                        width,
                        height,
                        stride,
                    });
                }
            }
            zwlr_screencopy_frame_v1::Event::Flags {
                flags: WEnum::Value(flags),
            } => {
                state.y_invert = flags.contains(zwlr_screencopy_frame_v1::Flags::YInvert);
            }
            zwlr_screencopy_frame_v1::Event::Ready { .. } => state.ready = true,
            zwlr_screencopy_frame_v1::Event::Failed => state.failed = true,
            _ => {}
        }
    }
}
