mod connection;
mod inbound;
pub mod latency;
mod live;
mod mock;
mod mock_turn;
#[cfg(test)]
mod tests;
mod transport;
pub(crate) mod wire;

use std::future::Future;
use std::pin::Pin;

use serde_json::{Map, Value};
use thiserror::Error;

pub use live::{LiveOptions, LiveSession};
pub(crate) use mock::selftest;

pub const INPUT_SAMPLE_RATE: u32 = 16_000;
pub const OUTPUT_SAMPLE_RATE: u32 = 24_000;
pub const PCM_BYTES_PER_SAMPLE: usize = 2;

pub type ToolCall = Map<String, Value>;
pub type ToolResponse = Map<String, Value>;

#[derive(Debug, Clone, PartialEq)]
pub enum VoiceEvent {
    Ready { resumed: bool },
    Audio(Vec<u8>),
    InputText(String),
    OutputText(String),
    UserStoppedSpeaking,
    Interrupted,
    TurnComplete,
    ToolCalls(Vec<ToolCall>),
    ToolCallsCancelled(Vec<String>),
    Searched(Vec<String>),
    Reconnecting,
    Closed(CloseReason),
}

#[derive(Debug, Error, Clone, PartialEq, Eq)]
pub enum CloseReason {
    #[error("Friday Cloud refused the Live connection ({0}).")]
    Refused(u16),
    #[error("{}", crate::account::USAGE_SPENT)]
    UsageSpent,
    #[error("{0}")]
    Policy(String),
    #[error("Friday Cloud Live connection closed ({0})")]
    Disconnected(u16),
    #[error("Friday Cloud Live request failed: {0}")]
    Request(String),
    #[error("Friday Cloud Live transport failed: {0}")]
    Transport(String),
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum CommandError {
    #[error("voice command queue is full")]
    Busy,
    #[error("voice session is closed")]
    Closed,
}

#[derive(Debug)]
pub enum VoiceInput {
    Audio(Vec<u8>),
    EndAudioStream,
    Frame(Vec<u8>),
    Image {
        jpeg: Vec<u8>,
        note: String,
    },
    Text(String),
    Context(String),
    ToolResponses {
        responses: Vec<ToolResponse>,
        screenshot: Option<Vec<u8>>,
    },
    DropConnection,
}

pub type VoiceFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

pub trait VoiceSession: Send {
    fn is_ready(&self) -> bool;
    fn reconnects(&self) -> usize;
    fn wants_automatic_frames(&self) -> bool;
    fn supports_deferred_tool_reply(&self) -> bool;
    fn set_holds_turns(&self, holds: bool);
    fn send(&self, input: VoiceInput) -> Result<(), CommandError>;
    fn next_event(&mut self) -> VoiceFuture<'_, Option<VoiceEvent>>;
    fn close(&mut self) -> VoiceFuture<'_, ()>;
}
