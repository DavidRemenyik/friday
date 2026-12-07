mod keyboard;

use friday_platform::{
    Action, Button, DisplayId, GridPoint, Input, PlatformError, ScrollDirection,
};
use num_traits::ToPrimitive;
use windows::Win32::Foundation::RECT;
use windows::Win32::UI::Input::KeyboardAndMouse as k;

use crate::display::{DpiContext, monitors};

pub(crate) use keyboard::{hotkey, type_text};

#[derive(Debug, Default)]
pub struct WindowsInput;

impl Input for WindowsInput {
    fn act(&self, action: &Action, display: DisplayId) -> Result<(), PlatformError> {
        match action {
            Action::Type { text } => return type_text(text),
            Action::Hotkey { keys } => return hotkey(keys),
            Action::Click { .. }
            | Action::Move { .. }
            | Action::Drag { .. }
            | Action::Scroll { .. } => {}
        }
        let _dpi = DpiContext::physical()?;
        let monitors = monitors()?;
        let monitor = monitors
            .iter()
            .find(|monitor| monitor.display.id == display)
            .ok_or_else(|| {
                PlatformError::unsupported("pointer input", "display is not connected")
            })?;
        let desktop = monitors.iter().fold(monitor.rect, |rect, monitor| RECT {
            left: rect.left.min(monitor.rect.left),
            top: rect.top.min(monitor.rect.top),
            right: rect.right.max(monitor.rect.right),
            bottom: rect.bottom.max(monitor.rect.bottom),
        });
        let at = |point| position(point, monitor.rect, desktop);
        match action {
            Action::Move { to } => send(&[at(*to)?]),
            Action::Click {
                at: point,
                button,
                count,
            } => {
                let (down, up) = match button {
                    Button::Left => (k::MOUSEEVENTF_LEFTDOWN, k::MOUSEEVENTF_LEFTUP),
                    Button::Right => (k::MOUSEEVENTF_RIGHTDOWN, k::MOUSEEVENTF_RIGHTUP),
                };
                let mut events = Vec::with_capacity(1 + 2 * usize::from(*count));
                events.push(at(*point)?);
                for _ in 0..*count {
                    events.extend([mouse(down, 0), mouse(up, 0)]);
                }
                send(&events)
            }
            Action::Drag { from, to } => send(&[
                at(*from)?,
                mouse(k::MOUSEEVENTF_LEFTDOWN, 0),
                at(*to)?,
                mouse(k::MOUSEEVENTF_LEFTUP, 0),
            ]),
            Action::Scroll {
                at: point,
                direction,
                clicks,
            } => {
                let (flags, sign) = match direction {
                    ScrollDirection::Up => (k::MOUSEEVENTF_WHEEL, 1),
                    ScrollDirection::Down => (k::MOUSEEVENTF_WHEEL, -1),
                    ScrollDirection::Left => (k::MOUSEEVENTF_HWHEEL, -1),
                    ScrollDirection::Right => (k::MOUSEEVENTF_HWHEEL, 1),
                };
                let delta = i32::try_from(i64::from(*clicks) * 120 * sign)
                    .map_err(|error| PlatformError::failed("scroll wheel delta", error))?;
                send(&[
                    at(*point)?,
                    mouse(flags, u32::from_ne_bytes(delta.to_ne_bytes())),
                ])
            }
            Action::Type { .. } | Action::Hotkey { .. } => Ok(()),
        }
    }
}

fn position(point: GridPoint, monitor: RECT, desktop: RECT) -> Result<k::INPUT, PlatformError> {
    let axis = |grid: f64, start, end, origin, limit| {
        let length = i64::from(end) - i64::from(start);
        let span = i64::from(limit) - i64::from(origin);
        if length <= 0 || !(1..=65_536).contains(&span) {
            return Err(PlatformError::unsupported(
                "absolute pointer",
                "virtual desktop axis outside 1..=65536 pixels",
            ));
        }
        let offset = (grid
            * f64::from(
                u32::try_from(length).map_err(|e| PlatformError::failed("pointer axis", e))?,
            )
            / GridPoint::MAX)
            .floor()
            .to_i64()
            .ok_or_else(|| PlatformError::failed("pointer axis", "invalid grid coordinate"))?;
        let pixel = i64::from(start) - i64::from(origin) + offset.min(length - 1);
        i32::try_from((pixel * 65_536 + span - 1) / span)
            .map_err(|e| PlatformError::failed("pointer axis", e))
    };
    Ok(k::INPUT {
        r#type: k::INPUT_MOUSE,
        Anonymous: k::INPUT_0 {
            mi: k::MOUSEINPUT {
                dx: axis(
                    point.x(),
                    monitor.left,
                    monitor.right,
                    desktop.left,
                    desktop.right,
                )?,
                dy: axis(
                    point.y(),
                    monitor.top,
                    monitor.bottom,
                    desktop.top,
                    desktop.bottom,
                )?,
                dwFlags: k::MOUSEEVENTF_MOVE | k::MOUSEEVENTF_ABSOLUTE | k::MOUSEEVENTF_VIRTUALDESK,
                ..Default::default()
            },
        },
    })
}

fn mouse(flags: k::MOUSE_EVENT_FLAGS, data: u32) -> k::INPUT {
    k::INPUT {
        r#type: k::INPUT_MOUSE,
        Anonymous: k::INPUT_0 {
            mi: k::MOUSEINPUT {
                dwFlags: flags,
                mouseData: data,
                ..Default::default()
            },
        },
    }
}

pub(crate) fn send(events: &[k::INPUT]) -> Result<(), PlatformError> {
    if events.is_empty() {
        return Ok(());
    }
    let length =
        u32::try_from(events.len()).map_err(|e| PlatformError::failed("input count", e))?;
    let size = i32::try_from(size_of::<k::INPUT>())
        .map_err(|e| PlatformError::failed("input record size", e))?;
    // SAFETY: [Buffer layout] The borrowed INPUT records have their discriminated union member initialized.
    let sent = unsafe { k::SendInput(events, size) };
    if sent == length {
        Ok(())
    } else {
        Err(PlatformError::failed(
            "send input",
            format!("inserted {sent}/{length} records (possibly blocked by desktop or UIPI)"),
        ))
    }
}
