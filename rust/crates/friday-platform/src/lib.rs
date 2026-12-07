mod error;
mod field;
mod geometry;
mod input;
mod screen;
mod talk_key;

pub use error::PlatformError;
pub use field::{CharRange, FieldText, TextField, WriteMode};
pub use geometry::{DisplayId, GridPoint, Rect};
pub use input::{Action, Button, Input, Key, ScrollDirection, UnknownKey};
pub use screen::{CaptureRequest, Display, Frame, Screen};
pub use talk_key::{Listening, TalkKey, TalkKeyEvent};
