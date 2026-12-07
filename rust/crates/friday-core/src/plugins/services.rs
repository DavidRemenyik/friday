use std::sync::Arc;

use serde_json::Value;

use crate::log::Log;

pub type SpeakerFn = Arc<dyn Fn(&str) + Send + Sync>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProviderInfo {
    pub available: bool,
    pub local: bool,
    pub open_ai: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AccountCredentials {
    pub gateway: String,
    pub token: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HandoffRequest {
    pub runner: String,
    pub goal: String,
    pub folder: String,
    pub agent: String,
}

pub trait HostServices: Send + Sync {
    fn capture(&self, _max_width: f64, _quality: f64) -> Result<Vec<u8>, String> {
        Err("Screen capture service is not available.".to_owned())
    }

    fn settle(&self) -> Result<(), String> {
        Err("Screen settle service is not available.".to_owned())
    }

    fn act(&self, _name: &str, _arguments: &Value) -> Result<Value, String> {
        Err("Desktop input service is not available.".to_owned())
    }

    fn provider_info(&self) -> Result<ProviderInfo, String> {
        Err("Model provider info service is not available.".to_owned())
    }

    fn generate(&self, _body: &Value) -> Result<Value, String> {
        Err("Model generation service is not available.".to_owned())
    }

    fn cancel_generate(&self) {}

    fn say(&self, _text: &str) -> Result<(), String> {
        Err("Voice output service is not available.".to_owned())
    }

    fn set_action_status(&self, _text: &str) -> Result<(), String> {
        Err("Voice status service is not available.".to_owned())
    }

    fn set_provider_status(&self, _lease: &str, _text: &str) -> Result<(), String> {
        Ok(())
    }

    fn clear_provider_status(&self, _lease: &str) {}

    fn set_provider_endpoint(&self, _lease: &str, _input: &Value) -> Result<Value, String> {
        Err("Local provider endpoint service is not available.".to_owned())
    }

    fn clear_provider_endpoint(&self, _lease: &str) {}

    fn tasks_op(&self, _op: &str, _input: &Value) -> Result<Value, String> {
        Err("Tasks service is not available.".to_owned())
    }

    fn handoff(&self, _request: HandoffRequest) -> Result<Value, String> {
        Err("Hand-off service is not available.".to_owned())
    }

    fn account(&self) -> Result<AccountCredentials, String> {
        Err("Account service is not available.".to_owned())
    }

    fn log(&self, extension_id: &str, text: &str) {
        Log::write(&format!("extension[{extension_id}]: {text}"));
    }

    fn deliver_note(&self, _note: &str) {}
}

#[derive(Debug, Default)]
pub struct DefaultHostServices;

impl HostServices for DefaultHostServices {}
