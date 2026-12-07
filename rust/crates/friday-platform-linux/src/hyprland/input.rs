use friday_platform::{
    Action, Button, DisplayId, GridPoint, Input, Key, PlatformError, ScrollDirection,
};
use wayland_client::delegate_noop;
use wayland_client::protocol::{wl_pointer, wl_seat};
use wayland_protocols_wlr::virtual_pointer::v1::client::{
    zwlr_virtual_pointer_manager_v1::ZwlrVirtualPointerManagerV1,
    zwlr_virtual_pointer_v1::ZwlrVirtualPointerV1,
};

use crate::output::{Outputs, State};

use super::{Hyprland, run, timed};

const WHAT: &str = "Hyprland input";

delegate_noop!(State: ignore ZwlrVirtualPointerManagerV1);
delegate_noop!(State: ignore ZwlrVirtualPointerV1);
delegate_noop!(State: ignore wl_seat::WlSeat);

impl Input for Hyprland {
    fn act(&self, action: &Action, id: DisplayId) -> Result<(), PlatformError> {
        match action {
            Action::Type { text } => run(timed("wtype").args(["--", text]), WHAT).map(|_| ()),
            Action::Hotkey { keys } => hotkey(keys),
            Action::Click { .. }
            | Action::Move { .. }
            | Action::Drag { .. }
            | Action::Scroll { .. } => pointer(action, id),
        }
    }
}

fn pointer(action: &Action, id: DisplayId) -> Result<(), PlatformError> {
    let mut outputs = Outputs::connect()?;
    let output = outputs.get(id)?;
    let qh = outputs.queue.handle();
    let manager: ZwlrVirtualPointerManagerV1 = outputs
        .globals
        .bind(&qh, 2..=2, ())
        .map_err(|error| PlatformError::unsupported(WHAT, error.to_string()))?;
    let seat: wl_seat::WlSeat = outputs
        .globals
        .bind(&qh, 1..=1, ())
        .map_err(|error| PlatformError::unsupported(WHAT, error.to_string()))?;
    let device =
        manager.create_virtual_pointer_with_output(Some(&seat), Some(&output.proxy), &qh, ());
    match action {
        Action::Click { at, button, count } => {
            outputs
                .queue
                .roundtrip(&mut State::default())
                .map_err(|error| PlatformError::failed(WHAT, error))?;
            std::thread::sleep(std::time::Duration::from_millis(50));
            move_to(&device, *at)?;
            let button = match button {
                Button::Left => 272,
                Button::Right => 273,
            };
            for _ in 0..*count {
                button_event(&device, button, wl_pointer::ButtonState::Pressed);
                button_event(&device, button, wl_pointer::ButtonState::Released);
            }
        }
        Action::Move { to } => move_to(&device, *to)?,
        Action::Drag { from, to } => {
            move_to(&device, *from)?;
            button_event(&device, 272, wl_pointer::ButtonState::Pressed);
            move_to(&device, *to)?;
            button_event(&device, 272, wl_pointer::ButtonState::Released);
        }
        Action::Scroll {
            at,
            direction,
            clicks,
        } => {
            move_to(&device, *at)?;
            let (axis, sign) = match direction {
                ScrollDirection::Up => (wl_pointer::Axis::VerticalScroll, -1),
                ScrollDirection::Down => (wl_pointer::Axis::VerticalScroll, 1),
                ScrollDirection::Left => (wl_pointer::Axis::HorizontalScroll, -1),
                ScrollDirection::Right => (wl_pointer::Axis::HorizontalScroll, 1),
            };
            let steps =
                i32::try_from(*clicks).map_err(|error| PlatformError::failed(WHAT, error))? * sign;
            device.axis_source(wl_pointer::AxisSource::Wheel);
            device.axis_discrete(0, axis, f64::from(steps) * 15.0, steps);
            device.frame();
        }
        Action::Type { .. } | Action::Hotkey { .. } => {
            return Err(crate::invalid(WHAT, "expected pointer action"));
        }
    }
    device.destroy();
    manager.destroy();
    outputs
        .queue
        .roundtrip(&mut State::default())
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    Ok(())
}

fn move_to(pointer: &ZwlrVirtualPointerV1, at: GridPoint) -> Result<(), PlatformError> {
    let grid = |coordinate: f64| {
        coordinate
            .round()
            .to_string()
            .parse::<u32>()
            .map_err(|error| PlatformError::failed(WHAT, error))
    };
    pointer.motion_absolute(0, grid(at.x())?, grid(at.y())?, 1001, 1001);
    pointer.frame();
    Ok(())
}

fn button_event(pointer: &ZwlrVirtualPointerV1, button: u32, state: wl_pointer::ButtonState) {
    pointer.button(0, button, state);
    pointer.frame();
}

fn hotkey(keys: &[Key]) -> Result<(), PlatformError> {
    let mut command = timed("wtype");
    for (down, key) in keys
        .iter()
        .map(|key| (true, key))
        .chain(keys.iter().rev().map(|key| (false, key)))
    {
        let (option, name) = match modifier(*key) {
            Some(name) => (if down { "-M" } else { "-m" }, name.into()),
            None => (if down { "-P" } else { "-p" }, key_name(*key)),
        };
        command.args([option, &name]);
    }
    if keys.is_empty() {
        return Ok(());
    }
    run(&mut command, WHAT).map(|_| ())
}

const fn modifier(key: Key) -> Option<&'static str> {
    match key {
        Key::Control => Some("ctrl"),
        Key::Shift => Some("shift"),
        Key::Alt => Some("alt"),
        Key::Super => Some("logo"),
        Key::Enter
        | Key::Tab
        | Key::Escape
        | Key::Space
        | Key::Backspace
        | Key::Delete
        | Key::Up
        | Key::Down
        | Key::Left
        | Key::Right
        | Key::Home
        | Key::End
        | Key::PageUp
        | Key::PageDown
        | Key::Function(_)
        | Key::Char(_) => None,
    }
}

fn key_name(key: Key) -> String {
    match key {
        Key::Control => "Control_L",
        Key::Shift => "Shift_L",
        Key::Alt => "Alt_L",
        Key::Super => "Super_L",
        Key::Enter => "Return",
        Key::Tab => "Tab",
        Key::Escape => "Escape",
        Key::Space => "space",
        Key::Backspace => "BackSpace",
        Key::Delete => "Delete",
        Key::Up => "Up",
        Key::Down => "Down",
        Key::Left => "Left",
        Key::Right => "Right",
        Key::Home => "Home",
        Key::End => "End",
        Key::PageUp => "Page_Up",
        Key::PageDown => "Page_Down",
        Key::Function(number) => return format!("F{number}"),
        Key::Char(character) => return format!("U{:04X}", u32::from(character)),
    }
    .into()
}
