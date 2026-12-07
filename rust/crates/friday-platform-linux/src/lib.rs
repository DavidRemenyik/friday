#![cfg(target_os = "linux")]

use std::io;
use std::sync::mpsc::Sender;

use friday_platform::{Input, Listening, PlatformError, Screen, TalkKey, TalkKeyEvent, TextField};

mod field;
mod frame;
mod hyprland;
mod kde;
mod output;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Desktop {
    Hyprland,
    Kde,
}

impl Desktop {
    pub fn detect() -> Result<Self, PlatformError> {
        if std::env::var_os("WAYLAND_DISPLAY").is_none()
            && std::env::var_os("WAYLAND_SOCKET").is_none()
        {
            return Err(PlatformError::unsupported("desktop", "no Wayland session"));
        }
        let desktop = std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default();
        desktop
            .split(':')
            .find_map(|name| {
                if name.eq_ignore_ascii_case("hyprland") {
                    Some(Self::Hyprland)
                } else if name.eq_ignore_ascii_case("kde") || name.eq_ignore_ascii_case("plasma") {
                    Some(Self::Kde)
                } else {
                    None
                }
            })
            .ok_or_else(|| PlatformError::unsupported("desktop", "expected Hyprland or KDE Plasma"))
    }

    pub fn screen(self) -> Box<dyn Screen> {
        match self {
            Self::Hyprland => Box::new(hyprland::Hyprland),
            Self::Kde => Box::new(kde::Kde),
        }
    }

    pub fn input(self) -> Box<dyn Input> {
        match self {
            Self::Hyprland => Box::new(hyprland::Hyprland),
            Self::Kde => Box::new(kde::Kde),
        }
    }

    pub fn talk_key(self) -> impl TalkKey {
        self
    }

    pub fn text_field(self) -> impl TextField {
        field::Field
    }
}

impl TalkKey for Desktop {
    fn listen(&self, events: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError> {
        match self {
            Self::Hyprland => hyprland::listen(events),
            Self::Kde => Err(PlatformError::unsupported(
                "talk key",
                "Plasma shortcuts do not provide passive bare right Ctrl press/release",
            )),
        }
    }
}

fn invalid(what: &'static str, detail: &'static str) -> PlatformError {
    PlatformError::failed(what, io::Error::new(io::ErrorKind::InvalidData, detail))
}
