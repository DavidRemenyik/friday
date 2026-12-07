use friday_platform::{Key, PlatformError};
use windows::Win32::UI::Input::KeyboardAndMouse as k;
use windows::Win32::UI::WindowsAndMessaging as w;

use super::send;

pub(crate) fn type_text(text: &str) -> Result<(), PlatformError> {
    let events: Vec<_> = text
        .encode_utf16()
        .flat_map(|unit| {
            [
                keyboard(k::VIRTUAL_KEY(0), unit, k::KEYEVENTF_UNICODE),
                keyboard(
                    k::VIRTUAL_KEY(0),
                    unit,
                    k::KEYEVENTF_UNICODE | k::KEYEVENTF_KEYUP,
                ),
            ]
        })
        .collect();
    send(&events)
}

fn keyboard(vk: k::VIRTUAL_KEY, unit: u16, flags: k::KEYBD_EVENT_FLAGS) -> k::INPUT {
    k::INPUT {
        r#type: k::INPUT_KEYBOARD,
        Anonymous: k::INPUT_0 {
            ki: k::KEYBDINPUT {
                wVk: vk,
                wScan: unit,
                dwFlags: flags,
                ..Default::default()
            },
        },
    }
}

pub(crate) fn hotkey(keys: &[Key]) -> Result<(), PlatformError> {
    let mut presses = Vec::new();
    for key in keys {
        let (vk, flags) = resolve(*key, &mut presses)?;
        push_key(&mut presses, vk, flags);
    }
    let mut events = Vec::with_capacity(presses.len().saturating_mul(2));
    events.extend(presses.iter().map(|&(vk, flags)| keyboard(vk, 0, flags)));
    events.extend(
        presses
            .iter()
            .rev()
            .map(|&(vk, flags)| keyboard(vk, 0, flags | k::KEYEVENTF_KEYUP)),
    );
    send(&events)
}

type Press = (k::VIRTUAL_KEY, k::KEYBD_EVENT_FLAGS);

fn push_key(presses: &mut Vec<Press>, vk: k::VIRTUAL_KEY, flags: k::KEYBD_EVENT_FLAGS) {
    if !presses.iter().any(|&(pressed, _)| pressed == vk) {
        presses.push((vk, flags));
    }
}

fn resolve(key: Key, presses: &mut Vec<Press>) -> Result<Press, PlatformError> {
    let extended = k::KEYEVENTF_EXTENDEDKEY;
    let plain = k::KEYBD_EVENT_FLAGS(0);
    let press = match key {
        Key::Control => (k::VK_LCONTROL, plain),
        Key::Shift => (k::VK_LSHIFT, plain),
        Key::Alt => (k::VK_LMENU, plain),
        Key::Super => (k::VK_LWIN, extended),
        Key::Enter => (k::VK_RETURN, plain),
        Key::Tab => (k::VK_TAB, plain),
        Key::Escape => (k::VK_ESCAPE, plain),
        Key::Space => (k::VK_SPACE, plain),
        Key::Backspace => (k::VK_BACK, plain),
        Key::Delete => (k::VK_DELETE, extended),
        Key::Up => (k::VK_UP, extended),
        Key::Down => (k::VK_DOWN, extended),
        Key::Left => (k::VK_LEFT, extended),
        Key::Right => (k::VK_RIGHT, extended),
        Key::Home => (k::VK_HOME, extended),
        Key::End => (k::VK_END, extended),
        Key::PageUp => (k::VK_PRIOR, extended),
        Key::PageDown => (k::VK_NEXT, extended),
        Key::Function(n @ 1..=24) => (k::VIRTUAL_KEY(k::VK_F1.0 + u16::from(n - 1)), plain),
        Key::Function(n) => {
            return Err(PlatformError::unsupported(
                "hotkey",
                format!("F{n} is not a Windows function key"),
            ));
        }
        Key::Char(ch) => {
            let unit = u16::try_from(u32::from(ch)).map_err(|_| {
                PlatformError::unsupported("hotkey", "character has no single UTF-16 unit")
            })?;
            // SAFETY: [FFI contract] No buffers; a null foreground handle is handled below.
            let window = unsafe { w::GetForegroundWindow() };
            if window.is_invalid() {
                return Err(PlatformError::unsupported(
                    "hotkey",
                    "no foreground keyboard layout",
                ));
            }
            // SAFETY: [FFI contract] A live or stale HWND is validated by the OS; no process-ID output.
            let thread = unsafe { w::GetWindowThreadProcessId(window, None) };
            if thread == 0 {
                return Err(PlatformError::unsupported(
                    "hotkey",
                    "foreground window changed",
                ));
            }
            // SAFETY: [FFI contract] The OS validates the thread ID and returns a borrowed layout.
            let layout = unsafe { k::GetKeyboardLayout(thread) };
            // SAFETY: [FFI contract] VkKeyScanExW takes only a UTF-16 unit and a borrowed layout handle.
            let mapped = unsafe { k::VkKeyScanExW(unit, layout) };
            let [vk, modifiers] = mapped.to_le_bytes();
            if mapped == -1 || modifiers & !7 != 0 {
                return Err(PlatformError::unsupported(
                    "hotkey",
                    format!("{ch:?} is not mapped in the active layout"),
                ));
            }
            for (mask, modifier) in [(1, k::VK_LSHIFT), (2, k::VK_LCONTROL), (4, k::VK_LMENU)] {
                if modifiers & mask != 0 {
                    push_key(presses, modifier, plain);
                }
            }
            (k::VIRTUAL_KEY(u16::from(vk)), plain)
        }
    };
    Ok(press)
}
