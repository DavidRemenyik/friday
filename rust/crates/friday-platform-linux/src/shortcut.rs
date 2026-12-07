use std::fmt;

const QT_KEY_ESCAPE: i32 = 0x0100_0000;
const QT_KEY_TAB: i32 = 0x0100_0001;
const QT_KEY_BACKSPACE: i32 = 0x0100_0003;
const QT_KEY_RETURN: i32 = 0x0100_0004;
const QT_KEY_DELETE: i32 = 0x0100_0007;
const QT_KEY_PAUSE: i32 = 0x0100_0008;
const QT_KEY_HOME: i32 = 0x0100_0010;
const QT_KEY_END: i32 = 0x0100_0011;
const QT_KEY_LEFT: i32 = 0x0100_0012;
const QT_KEY_UP: i32 = 0x0100_0013;
const QT_KEY_RIGHT: i32 = 0x0100_0014;
const QT_KEY_DOWN: i32 = 0x0100_0015;
const QT_KEY_PAGE_UP: i32 = 0x0100_0016;
const QT_KEY_PAGE_DOWN: i32 = 0x0100_0017;
const QT_KEY_F1: i32 = 0x0100_0030;
const QT_KEY_SPACE: i32 = 0x0000_0020;

const QT_SHIFT: i32 = 0x0200_0000;
const QT_CTRL: i32 = 0x0400_0000;
const QT_ALT: i32 = 0x0800_0000;
const QT_META: i32 = 0x1000_0000;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ShortcutModifiers(u8);

impl ShortcutModifiers {
    pub const NONE: Self = Self(0);
    pub const CTRL: Self = Self(1 << 0);
    pub const ALT: Self = Self(1 << 1);
    pub const SHIFT: Self = Self(1 << 2);
    pub const META: Self = Self(1 << 3);

    #[must_use]
    pub const fn union(self, other: Self) -> Self {
        Self(self.0 | other.0)
    }

    pub const fn contains(self, other: Self) -> bool {
        (self.0 & other.0) == other.0
    }

    const fn qt_bits(self) -> i32 {
        (if self.contains(Self::CTRL) {
            QT_CTRL
        } else {
            0
        }) | (if self.contains(Self::ALT) { QT_ALT } else { 0 })
            | (if self.contains(Self::SHIFT) {
                QT_SHIFT
            } else {
                0
            })
            | (if self.contains(Self::META) {
                QT_META
            } else {
                0
            })
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShortcutKey {
    Pause,
    Space,
    Tab,
    Enter,
    Escape,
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

impl ShortcutKey {
    pub(crate) fn qt_code(self) -> Result<i32, InvalidShortcut> {
        match self {
            Self::Pause => Ok(QT_KEY_PAUSE),
            Self::Space => Ok(QT_KEY_SPACE),
            Self::Tab => Ok(QT_KEY_TAB),
            Self::Enter => Ok(QT_KEY_RETURN),
            Self::Escape => Ok(QT_KEY_ESCAPE),
            Self::Backspace => Ok(QT_KEY_BACKSPACE),
            Self::Delete => Ok(QT_KEY_DELETE),
            Self::Up => Ok(QT_KEY_UP),
            Self::Down => Ok(QT_KEY_DOWN),
            Self::Left => Ok(QT_KEY_LEFT),
            Self::Right => Ok(QT_KEY_RIGHT),
            Self::Home => Ok(QT_KEY_HOME),
            Self::End => Ok(QT_KEY_END),
            Self::PageUp => Ok(QT_KEY_PAGE_UP),
            Self::PageDown => Ok(QT_KEY_PAGE_DOWN),
            Self::Function(n) if (1..=24).contains(&n) => Ok(QT_KEY_F1 + i32::from(n - 1)),
            Self::Function(n) => Err(InvalidShortcut(format!("F{n}"))),
            Self::Char(c) if c.is_ascii_graphic() => Ok(i32::from(c.to_ascii_uppercase() as u8)),
            Self::Char(c) => Err(InvalidShortcut(c.to_string())),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ShortcutTrigger {
    pub modifiers: ShortcutModifiers,
    pub key: ShortcutKey,
}

impl Default for ShortcutTrigger {
    fn default() -> Self {
        Self::pause()
    }
}

impl ShortcutTrigger {
    pub const fn pause() -> Self {
        Self::new(ShortcutModifiers::NONE, ShortcutKey::Pause)
    }

    pub const fn new(modifiers: ShortcutModifiers, key: ShortcutKey) -> Self {
        Self { modifiers, key }
    }

    pub fn parse(spec: &str) -> Result<Self, InvalidShortcut> {
        let mut modifiers = ShortcutModifiers::NONE;
        let mut key = None;
        for raw in spec.split('+').map(str::trim) {
            if raw.is_empty() {
                return Err(InvalidShortcut(spec.to_owned()));
            }
            if key.is_some() {
                return Err(InvalidShortcut(spec.to_owned()));
            }
            match raw.to_ascii_lowercase().as_str() {
                "ctrl" | "control" => modifiers = modifiers.union(ShortcutModifiers::CTRL),
                "alt" => modifiers = modifiers.union(ShortcutModifiers::ALT),
                "shift" => modifiers = modifiers.union(ShortcutModifiers::SHIFT),
                "meta" | "super" | "win" => modifiers = modifiers.union(ShortcutModifiers::META),
                other => key = Some(parse_key(other, spec)?),
            }
        }
        let key = key.ok_or_else(|| InvalidShortcut(spec.to_owned()))?;
        let trigger = Self { modifiers, key };
        let _ = trigger.qt_key_code()?;
        Ok(trigger)
    }

    pub(crate) fn qt_key_code(self) -> Result<i32, InvalidShortcut> {
        Ok(self.modifiers.qt_bits() | self.key.qt_code()?)
    }
}

impl fmt::Display for ShortcutTrigger {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if self.modifiers.contains(ShortcutModifiers::CTRL) {
            f.write_str("Ctrl+")?;
        }
        if self.modifiers.contains(ShortcutModifiers::ALT) {
            f.write_str("Alt+")?;
        }
        if self.modifiers.contains(ShortcutModifiers::SHIFT) {
            f.write_str("Shift+")?;
        }
        if self.modifiers.contains(ShortcutModifiers::META) {
            f.write_str("Meta+")?;
        }
        match self.key {
            ShortcutKey::Pause => f.write_str("Pause"),
            ShortcutKey::Space => f.write_str("Space"),
            ShortcutKey::Tab => f.write_str("Tab"),
            ShortcutKey::Enter => f.write_str("Return"),
            ShortcutKey::Escape => f.write_str("Esc"),
            ShortcutKey::Backspace => f.write_str("Backspace"),
            ShortcutKey::Delete => f.write_str("Del"),
            ShortcutKey::Up => f.write_str("Up"),
            ShortcutKey::Down => f.write_str("Down"),
            ShortcutKey::Left => f.write_str("Left"),
            ShortcutKey::Right => f.write_str("Right"),
            ShortcutKey::Home => f.write_str("Home"),
            ShortcutKey::End => f.write_str("End"),
            ShortcutKey::PageUp => f.write_str("PgUp"),
            ShortcutKey::PageDown => f.write_str("PgDown"),
            ShortcutKey::Function(n) => write!(f, "F{n}"),
            ShortcutKey::Char(c) => write!(f, "{}", c.to_ascii_uppercase()),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvalidShortcut(pub String);

impl fmt::Display for InvalidShortcut {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "invalid shortcut trigger: {}", self.0)
    }
}

impl std::error::Error for InvalidShortcut {}

fn parse_key(lower: &str, original: &str) -> Result<ShortcutKey, InvalidShortcut> {
    match lower {
        "pause" => Ok(ShortcutKey::Pause),
        "space" => Ok(ShortcutKey::Space),
        "tab" => Ok(ShortcutKey::Tab),
        "enter" | "return" => Ok(ShortcutKey::Enter),
        "esc" | "escape" => Ok(ShortcutKey::Escape),
        "backspace" => Ok(ShortcutKey::Backspace),
        "del" | "delete" => Ok(ShortcutKey::Delete),
        "up" => Ok(ShortcutKey::Up),
        "down" => Ok(ShortcutKey::Down),
        "left" => Ok(ShortcutKey::Left),
        "right" => Ok(ShortcutKey::Right),
        "home" => Ok(ShortcutKey::Home),
        "end" => Ok(ShortcutKey::End),
        "pgup" | "pageup" | "page_up" => Ok(ShortcutKey::PageUp),
        "pgdown" | "pagedown" | "page_down" => Ok(ShortcutKey::PageDown),
        other => {
            if let Some(rest) = other.strip_prefix('f')
                && let Ok(n) = rest.parse::<u8>()
                && (1..=24).contains(&n)
            {
                return Ok(ShortcutKey::Function(n));
            }
            let mut chars = other.chars();
            if let (Some(c), None) = (chars.next(), chars.next())
                && c.is_ascii_graphic()
            {
                return Ok(ShortcutKey::Char(c.to_ascii_uppercase()));
            }
            Err(InvalidShortcut(original.to_owned()))
        }
    }
}

#[cfg(test)]
mod tests;
