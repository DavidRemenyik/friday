use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Capability {
    Screen,
    Input,
    Model,
    Voice,
    Provider,
    Tasks,
    Account,
}

impl Capability {
    pub const ALL: [Self; 7] = [
        Self::Screen,
        Self::Input,
        Self::Model,
        Self::Voice,
        Self::Provider,
        Self::Tasks,
        Self::Account,
    ];

    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Screen => "screen",
            Self::Input => "input",
            Self::Model => "model",
            Self::Voice => "voice",
            Self::Provider => "provider",
            Self::Tasks => "tasks",
            Self::Account => "account",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw {
            "screen" => Some(Self::Screen),
            "input" => Some(Self::Input),
            "model" => Some(Self::Model),
            "voice" => Some(Self::Voice),
            "provider" => Some(Self::Provider),
            "tasks" => Some(Self::Tasks),
            "account" => Some(Self::Account),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum HostOp {
    Capture,
    Settle,
    Act,
    Provider,
    Generate,
    Cancel,
    Say,
    Status,
    Model,
    Tasks,
    Read,
    Reply,
    Answer,
    Handoff,
    Account,
    Log,
}

impl HostOp {
    pub const ALL: [Self; 16] = [
        Self::Capture,
        Self::Settle,
        Self::Act,
        Self::Provider,
        Self::Generate,
        Self::Cancel,
        Self::Say,
        Self::Status,
        Self::Model,
        Self::Tasks,
        Self::Read,
        Self::Reply,
        Self::Answer,
        Self::Handoff,
        Self::Account,
        Self::Log,
    ];

    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Capture => "capture",
            Self::Settle => "settle",
            Self::Act => "act",
            Self::Provider => "provider",
            Self::Generate => "generate",
            Self::Cancel => "cancel",
            Self::Say => "say",
            Self::Status => "status",
            Self::Model => "model",
            Self::Tasks => "tasks",
            Self::Read => "read",
            Self::Reply => "reply",
            Self::Answer => "answer",
            Self::Handoff => "handoff",
            Self::Account => "account",
            Self::Log => "log",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw {
            "capture" => Some(Self::Capture),
            "settle" => Some(Self::Settle),
            "act" => Some(Self::Act),
            "provider" => Some(Self::Provider),
            "generate" => Some(Self::Generate),
            "cancel" => Some(Self::Cancel),
            "say" => Some(Self::Say),
            "status" => Some(Self::Status),
            "model" => Some(Self::Model),
            "tasks" => Some(Self::Tasks),
            "read" => Some(Self::Read),
            "reply" => Some(Self::Reply),
            "answer" => Some(Self::Answer),
            "handoff" => Some(Self::Handoff),
            "account" => Some(Self::Account),
            "log" => Some(Self::Log),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "lowercase")]
pub enum HostRequest {
    Capture {
        #[serde(rename = "maxWidth", skip_serializing_if = "Option::is_none")]
        max_width: Option<f64>,
        #[serde(skip_serializing_if = "Option::is_none")]
        quality: Option<f64>,
    },
    Settle,
    Act {
        name: String,
        #[serde(default)]
        arguments: Value,
    },
    Provider,
    Generate {
        body: Value,
    },
    Cancel,
    Say {
        text: String,
    },
    Status {
        #[serde(skip_serializing_if = "Option::is_none")]
        lease: Option<String>,
        text: String,
    },
    Model {
        lease: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        url: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        model: Option<String>,
        #[serde(rename = "visionURL", skip_serializing_if = "Option::is_none")]
        vision_url: Option<String>,
        #[serde(rename = "visionModel", skip_serializing_if = "Option::is_none")]
        vision_model: Option<String>,
    },
    Tasks,
    Read {
        id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        limit: Option<u32>,
    },
    Reply {
        id: String,
        text: String,
    },
    Answer {
        id: String,
        answers: Value,
    },
    Handoff {
        runner: String,
        goal: String,
        folder: String,
        agent: String,
    },
    Account,
    Log {
        text: String,
    },
}
