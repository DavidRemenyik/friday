use crate::{PlatformError, Rect};

/// A span of text counted in characters (Unicode scalar values).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CharRange {
    pub start: usize,
    pub len: usize,
}

#[derive(Debug, Clone, PartialEq)]
pub struct FieldText {
    pub app: String,
    pub text: String,
    pub selection: CharRange,
    pub bounds: Option<Rect>,
    /// Password fields are never read: `text` is empty when this is set.
    pub secure: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WriteMode {
    Insert,
    ReplaceAll,
}

pub trait TextField: Send + Sync {
    /// `None` when no text field has the keyboard.
    fn focused(&self) -> Result<Option<FieldText>, PlatformError>;
    fn write(&self, text: &str, mode: WriteMode) -> Result<(), PlatformError>;
}
