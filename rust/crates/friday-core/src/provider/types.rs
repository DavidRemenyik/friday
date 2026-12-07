use std::fmt;

use friday_setup::config::{
    MEMORY_MODEL, OMO_CHATGPT_FAST_MODEL, OMO_CHATGPT_MODEL, OMO_CLAUDE_FAST_MODEL,
    OMO_CLAUDE_MODEL, WORKER_MODEL,
};
use serde::{Deserialize, Serialize};
use url::Url;

use crate::account::SecretString;

pub const DEFAULT_GEMINI_BASE: &str = "https://generativelanguage.googleapis.com";
pub const DEFAULT_GEMINI_LIVE_BASE: &str = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent";
pub const DEFAULT_OPENAI_BASE: &str = "https://api.openai.com/v1";
pub const DEFAULT_OPENROUTER_BASE: &str = "https://openrouter.ai/api/v1";
pub const DEFAULT_ANTHROPIC_BASE: &str = "https://api.anthropic.com/v1";
pub const OPENAI_DRIVE_MODEL: &str = "gpt-5.4-mini";
pub const OPENAI_SEARCH_MODEL: &str = "gpt-5-nano";
pub const REALTIME_DEFAULT_MODEL: &str = "gpt-realtime-2.1-mini";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
pub enum Backend {
    #[default]
    #[serde(rename = "cloud")]
    Cloud,
    #[serde(rename = "gemini")]
    Gemini,
    #[serde(rename = "openai")]
    OpenAI,
    #[serde(rename = "omoChatGPT")]
    OmoChatGPT,
    #[serde(rename = "openrouter")]
    OpenRouter,
    #[serde(rename = "anthropic")]
    Anthropic,
    #[serde(rename = "omoClaude")]
    OmoClaude,
    #[serde(rename = "custom")]
    Custom,
}

impl Backend {
    pub const ALL: [Self; 8] = [
        Self::Cloud,
        Self::Gemini,
        Self::OpenAI,
        Self::OmoChatGPT,
        Self::OpenRouter,
        Self::Anthropic,
        Self::OmoClaude,
        Self::Custom,
    ];

    pub const fn id(self) -> &'static str {
        match self {
            Self::Cloud => "cloud",
            Self::Gemini => "gemini",
            Self::OpenAI => "openai",
            Self::OmoChatGPT => "omoChatGPT",
            Self::OpenRouter => "openrouter",
            Self::Anthropic => "anthropic",
            Self::OmoClaude => "omoClaude",
            Self::Custom => "custom",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw {
            "cloud" => Some(Self::Cloud),
            "gemini" => Some(Self::Gemini),
            "openai" => Some(Self::OpenAI),
            "omoChatGPT" => Some(Self::OmoChatGPT),
            "openrouter" => Some(Self::OpenRouter),
            "anthropic" => Some(Self::Anthropic),
            "omoClaude" => Some(Self::OmoClaude),
            "custom" => Some(Self::Custom),
            _ => None,
        }
    }

    pub const fn title(self) -> &'static str {
        match self {
            Self::Cloud => "Friday Cloud",
            Self::Gemini => "Gemini API",
            Self::OpenAI => "OpenAI",
            Self::OmoChatGPT => "ChatGPT (from omo)",
            Self::OpenRouter => "OpenRouter",
            Self::Anthropic => "Anthropic",
            Self::OmoClaude => "Claude (from omo)",
            Self::Custom => "Custom API",
        }
    }

    pub const fn default_chat_model(self) -> &'static str {
        match self {
            Self::Cloud | Self::Gemini => WORKER_MODEL,
            Self::OpenAI => "gpt-4.1",
            Self::OmoChatGPT => OMO_CHATGPT_MODEL,
            Self::OpenRouter => "google/gemini-2.5-pro",
            Self::Anthropic => "claude-sonnet-4-5",
            Self::OmoClaude => OMO_CLAUDE_MODEL,
            Self::Custom => "",
        }
    }

    pub const fn default_fast_model(self) -> &'static str {
        match self {
            Self::Cloud | Self::Gemini => MEMORY_MODEL,
            Self::OpenAI => "gpt-4.1-mini",
            Self::OmoChatGPT => OMO_CHATGPT_FAST_MODEL,
            Self::OpenRouter => "google/gemini-2.5-flash",
            Self::Anthropic => "claude-haiku-4-5",
            Self::OmoClaude => OMO_CLAUDE_FAST_MODEL,
            Self::Custom => "",
        }
    }

    pub const fn key_placeholder(self) -> &'static str {
        match self {
            Self::Cloud | Self::OmoChatGPT | Self::OmoClaude => "",
            Self::Gemini => "AIza...",
            Self::OpenAI => "sk-...",
            Self::OpenRouter => "sk-or-...",
            Self::Anthropic => "sk-ant-...",
            Self::Custom => "API key (optional for localhost)",
        }
    }

    pub const fn key_hint(self) -> &'static str {
        match self {
            Self::Cloud => "",
            Self::Gemini => {
                "Google AI Studio key \u{2014} supports voice, chat, screen control, and writing."
            }
            Self::OpenAI => {
                "OpenAI API key \u{2014} powers voice, chat, writing, memory, web search, and screen control."
            }
            Self::OmoChatGPT => {
                "Uses your ChatGPT sign-in from omo. Voice uses on-device speech unless a Gemini key is set."
            }
            Self::OpenRouter => {
                "OpenRouter API key \u{2014} powers chat, writing, and memory across models. Voice uses on-device speech."
            }
            Self::Anthropic => {
                "Anthropic API key \u{2014} powers chat, writing, and memory. Voice uses on-device speech."
            }
            Self::OmoClaude => {
                "Uses your Claude sign-in from omo. Text only; function calling isn\u{2019}t available. Voice uses on-device speech unless a Gemini key is set."
            }
            Self::Custom => {
                "Any OpenAI-compatible endpoint (Ollama, LiteLLM, vLLM, etc.). Voice uses on-device speech."
            }
        }
    }

    pub const fn uses_omo_sign_in(self) -> bool {
        matches!(self, Self::OmoChatGPT | Self::OmoClaude)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProviderSettings {
    #[serde(default)]
    pub backend: Backend,
    #[serde(default = "empty_secret", rename = "geminiKey")]
    pub gemini_key: SecretString,
    #[serde(default = "empty_secret", rename = "textKey")]
    pub text_key: SecretString,
    #[serde(default, rename = "baseURL")]
    pub base_url: String,
    #[serde(default, rename = "chatModel")]
    pub chat_model: String,
    #[serde(default, rename = "fastModel")]
    pub fast_model: String,
    #[serde(default, rename = "liveModel")]
    pub live_model: String,
}

impl Default for ProviderSettings {
    fn default() -> Self {
        Self {
            backend: Backend::Cloud,
            gemini_key: empty_secret(),
            text_key: empty_secret(),
            base_url: String::new(),
            chat_model: String::new(),
            fast_model: String::new(),
            live_model: String::new(),
        }
    }
}

fn empty_secret() -> SecretString {
    SecretString::new("")
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Endpoint {
    pub owner: String,
    pub url: Url,
    pub model: String,
    pub vision_url: Option<Url>,
    pub vision_model: Option<String>,
}

#[derive(Clone)]
pub struct ProviderSnapshot {
    pub backend: Backend,
    pub gemini_key: SecretString,
    pub text_key: SecretString,
    pub base_url: String,
    pub chat_model: String,
    pub fast_model: String,
    pub live_model: String,
    pub gemini_base: String,
    pub gemini_live_base: String,
    pub openai_base: String,
    pub openrouter_base: String,
    pub anthropic_base: String,
    pub endpoint: Option<Endpoint>,
}

impl fmt::Debug for ProviderSnapshot {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ProviderSnapshot")
            .field("backend", &self.backend)
            .field("gemini_key", &self.gemini_key)
            .field("text_key", &self.text_key)
            .field("base_url", &self.base_url)
            .field("chat_model", &self.chat_model)
            .field("fast_model", &self.fast_model)
            .field("live_model", &self.live_model)
            .field("endpoint", &self.endpoint)
            .finish_non_exhaustive()
    }
}

#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors Swift Provider readiness flags for UI subscribers"
)]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProviderReadiness {
    pub backend: Backend,
    pub uses_local: bool,
    pub uses_cloud: bool,
    pub uses_own_key_ready: bool,
    pub is_ready: bool,
    pub can_talk: bool,
    pub uses_openai_voice: bool,
    pub uses_speech_session: bool,
    pub can_use_computer_use: bool,
    pub uses_openai_drive: bool,
    pub status_title: String,
    pub status_subtitle: String,
}

#[derive(Debug, Clone)]
pub struct RealtimeRequest {
    pub url: Url,
    pub authorization: SecretString,
}

pub fn realtime_model_name(custom: &str) -> String {
    let trimmed = custom.trim();
    if trimmed.is_empty() {
        REALTIME_DEFAULT_MODEL.to_owned()
    } else {
        trimmed.to_owned()
    }
}
