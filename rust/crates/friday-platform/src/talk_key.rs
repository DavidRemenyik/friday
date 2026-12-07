use std::sync::mpsc::Sender;
use std::time::Instant;

use crate::PlatformError;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TalkKeyEvent {
    Down(Instant),
    Up(Instant),
    /// Another key went down while the talk key was held, so this press is a
    /// shortcut and not a gesture. Systems that cannot see other keys never send it.
    OtherKey(Instant),
}

/// Listening lasts as long as this value lives.
pub trait Listening: Send {}

/// Hearing the talk key everywhere, without taking it away from other apps.
pub trait TalkKey: Send + Sync {
    fn listen(&self, events: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError>;
}
