use friday_platform::{
    Action, Button, DisplayId, GridPoint, Input, Key, PlatformError, Rect, ScrollDirection,
};
use wayland_client::globals::BindError;
use wayland_client::{Proxy, delegate_noop};

use crate::output::{Outputs, State};

use super::Kde;
use super::fake_input::protocol::org_kde_kwin_fake_input::OrgKdeKwinFakeInput;

const WHAT: &str = "KDE fake input";
const BTN_LEFT: u32 = 272;
const BTN_RIGHT: u32 = 273;
const PRESSED: u32 = 1;
const RELEASED: u32 = 0;
const AXIS_VERTICAL: u32 = 0;
const AXIS_HORIZONTAL: u32 = 1;

delegate_noop!(State: ignore OrgKdeKwinFakeInput);

impl Input for Kde {
    fn act(&self, action: &Action, id: DisplayId) -> Result<(), PlatformError> {
        let mut outputs = Outputs::connect()?;
        let bounds = outputs.get(id)?.display.bounds;
        let qh = outputs.queue.handle();
        let fake: OrgKdeKwinFakeInput =
            outputs
                .globals
                .bind(&qh, 3..=6, ())
                .map_err(|error| match error {
                    BindError::NotPresent => PlatformError::Denied { what: WHAT },
                    BindError::UnsupportedVersion => {
                        PlatformError::unsupported(WHAT, error.to_string())
                    }
                })?;
        fake.authenticate("Friday".into(), "Desktop automation".into());
        let outcome = dispatch(&fake, &mut outputs.queue, action, bounds);
        if fake.version() >= 5 {
            fake.destroy();
        }
        let flushed = outputs
            .queue
            .roundtrip(&mut State::default())
            .map(|_| ())
            .map_err(|error| PlatformError::failed(WHAT, error));
        outcome.and(flushed)
    }
}

fn dispatch(
    fake: &OrgKdeKwinFakeInput,
    queue: &mut wayland_client::EventQueue<State>,
    action: &Action,
    bounds: Rect,
) -> Result<(), PlatformError> {
    match action {
        Action::Type { text } => {
            require_keysym(fake)?;
            for character in text.chars() {
                let key = match character {
                    '\n' => Key::Enter,
                    '\t' => Key::Tab,
                    _ => Key::Char(character),
                };
                send_keysym(fake, key, PRESSED);
                send_keysym(fake, key, RELEASED);
            }
        }
        Action::Hotkey { keys } => {
            require_keysym(fake)?;
            for &key in keys {
                send_keysym(fake, key, PRESSED);
            }
            for &key in keys.iter().rev() {
                send_keysym(fake, key, RELEASED);
            }
        }
        Action::Click { at, button, count } => {
            move_to(fake, bounds, *at);
            queue
                .roundtrip(&mut State::default())
                .map_err(|error| PlatformError::failed(WHAT, error))?;
            std::thread::sleep(std::time::Duration::from_millis(50));
            let code = match button {
                Button::Left => BTN_LEFT,
                Button::Right => BTN_RIGHT,
            };
            for _ in 0..*count {
                fake.button(code, PRESSED);
                fake.button(code, RELEASED);
            }
        }
        Action::Move { to } => move_to(fake, bounds, *to),
        Action::Drag { from, to } => {
            move_to(fake, bounds, *from);
            fake.button(BTN_LEFT, PRESSED);
            move_to(fake, bounds, *to);
            fake.button(BTN_LEFT, RELEASED);
        }
        Action::Scroll {
            at,
            direction,
            clicks,
        } => {
            move_to(fake, bounds, *at);
            let steps = i32::try_from(*clicks).unwrap_or(i32::MAX);
            let (axis, delta) = match direction {
                ScrollDirection::Up => (AXIS_VERTICAL, -f64::from(steps) * 15.0),
                ScrollDirection::Down => (AXIS_VERTICAL, f64::from(steps) * 15.0),
                ScrollDirection::Left => (AXIS_HORIZONTAL, -f64::from(steps) * 15.0),
                ScrollDirection::Right => (AXIS_HORIZONTAL, f64::from(steps) * 15.0),
            };
            fake.axis(axis, delta);
        }
    }
    Ok(())
}

fn require_keysym(fake: &OrgKdeKwinFakeInput) -> Result<(), PlatformError> {
    if fake.version() >= 6 {
        Ok(())
    } else {
        Err(PlatformError::unsupported(
            WHAT,
            "org_kde_kwin_fake_input v6 (keyboard_keysym) is required",
        ))
    }
}

fn move_to(fake: &OrgKdeKwinFakeInput, bounds: Rect, point: GridPoint) {
    let (x, y) = point.desktop_pixel(bounds);
    let max_x = bounds.x + (bounds.width - 1.0).max(0.0);
    let max_y = bounds.y + (bounds.height - 1.0).max(0.0);
    fake.pointer_motion_absolute(x.clamp(bounds.x, max_x), y.clamp(bounds.y, max_y));
}

fn send_keysym(fake: &OrgKdeKwinFakeInput, key: Key, state: u32) {
    fake.keyboard_keysym(keysym(key), state);
}

const fn keysym(key: Key) -> u32 {
    match key {
        Key::Control => 0xffe3,
        Key::Shift => 0xffe1,
        Key::Alt => 0xffe9,
        Key::Super => 0xffeb,
        Key::Enter => 0xff0d,
        Key::Tab => 0xff09,
        Key::Escape => 0xff1b,
        Key::Space => 0x20,
        Key::Backspace => 0xff08,
        Key::Delete => 0xffff,
        Key::Up => 0xff52,
        Key::Down => 0xff54,
        Key::Left => 0xff51,
        Key::Right => 0xff53,
        Key::Home => 0xff50,
        Key::End => 0xff57,
        Key::PageUp => 0xff55,
        Key::PageDown => 0xff56,
        Key::Function(n) => 0xffbd + n as u32,
        Key::Char(c) => {
            let code = c as u32;
            if code <= 0xff {
                code
            } else {
                code | 0x0100_0000
            }
        }
    }
}
