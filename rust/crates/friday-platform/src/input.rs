use std::str::FromStr;

use crate::{DisplayId, GridPoint, PlatformError};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Button {
    Left,
    Right,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScrollDirection {
    Up,
    Down,
    Left,
    Right,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Key {
    Control,
    Shift,
    Alt,
    Super,
    Enter,
    Tab,
    Escape,
    Space,
    Backspace,
    Delete,
    Up,
    Down,
    Left,
    Right,
    Home,
    End,
    PageUp,
    PageDown,
    Function(u8),
    Char(char),
}

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
#[error("there is no key called {0}")]
pub struct UnknownKey(pub String);

impl FromStr for Key {
    type Err = UnknownKey;

    fn from_str(name: &str) -> Result<Self, Self::Err> {
        let lower = name.to_lowercase();
        let plain = lower
            .strip_suffix("_l")
            .or_else(|| lower.strip_suffix("_r"))
            .unwrap_or(&lower);
        Ok(match plain {
            "control" | "ctrl" => Self::Control,
            "shift" => Self::Shift,
            "alt" | "option" => Self::Alt,
            "super" | "meta" | "command" | "cmd" | "win" => Self::Super,
            "enter" | "return" => Self::Enter,
            "tab" => Self::Tab,
            "escape" | "esc" => Self::Escape,
            "space" => Self::Space,
            "backspace" => Self::Backspace,
            "delete" => Self::Delete,
            "up" => Self::Up,
            "down" => Self::Down,
            "left" => Self::Left,
            "right" => Self::Right,
            "home" => Self::Home,
            "end" => Self::End,
            "page_up" | "pageup" => Self::PageUp,
            "page_down" | "pagedown" => Self::PageDown,
            "plus" => Self::Char('='),
            "minus" => Self::Char('-'),
            other => function_key(other)
                .or_else(|| single_char(other))
                .ok_or_else(|| UnknownKey(name.to_owned()))?,
        })
    }
}

fn function_key(name: &str) -> Option<Key> {
    let number: u8 = name.strip_prefix('f')?.parse().ok()?;
    (1..=24).contains(&number).then_some(Key::Function(number))
}

fn single_char(name: &str) -> Option<Key> {
    let mut chars = name.chars();
    let first = chars.next()?;
    chars.next().is_none().then_some(Key::Char(first))
}

#[derive(Debug, Clone, PartialEq)]
pub enum Action {
    Click {
        at: GridPoint,
        button: Button,
        count: u8,
    },
    Move {
        to: GridPoint,
    },
    Drag {
        from: GridPoint,
        to: GridPoint,
    },
    Type {
        text: String,
    },
    Hotkey {
        keys: Vec<Key>,
    },
    Scroll {
        at: GridPoint,
        direction: ScrollDirection,
        clicks: u32,
    },
}

/// Acting on the screen. Calls may block; run them off the UI thread.
pub trait Input: Send + Sync {
    /// Grid points are read against `display`.
    fn act(&self, action: &Action, display: DisplayId) -> Result<(), PlatformError>;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_key_names_models_send() {
        let cases = [
            ("control_l", Key::Control),
            ("Win", Key::Super),
            ("command", Key::Super),
            ("alt_r", Key::Alt),
            ("Return", Key::Enter),
            ("page_down", Key::PageDown),
            ("plus", Key::Char('=')),
            ("f12", Key::Function(12)),
            ("a", Key::Char('a')),
        ];
        for (name, key) in cases {
            assert_eq!(name.parse::<Key>(), Ok(key), "{name}");
        }
    }

    #[test]
    fn refuses_names_no_keyboard_has() {
        for name in ["f25", "hyperdrive", ""] {
            assert_eq!(
                name.parse::<Key>(),
                Err(UnknownKey(name.to_owned())),
                "{name}"
            );
        }
    }
}
