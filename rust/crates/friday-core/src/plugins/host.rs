use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock, RwLock};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;
use friday_plugin_abi::HostOp;
use serde_json::{Value, json};

use super::permissions::check_permission;
use super::services::{HandoffRequest, HostServices, SpeakerFn};

pub struct PluginBinding {
    pub extension_id: String,
    pub uses: BTreeSet<String>,
    pub lease: String,
    pub services: Arc<dyn HostServices>,
    pub speaker: Arc<RwLock<Option<SpeakerFn>>>,
}

impl fmt::Debug for PluginBinding {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PluginBinding")
            .field("extension_id", &self.extension_id)
            .field("uses", &self.uses)
            .finish_non_exhaustive()
    }
}

static NEXT_SLOT_ID: AtomicUsize = AtomicUsize::new(1);
static BINDINGS: OnceLock<RwLock<BTreeMap<usize, Arc<PluginBinding>>>> = OnceLock::new();

fn bindings_map() -> &'static RwLock<BTreeMap<usize, Arc<PluginBinding>>> {
    BINDINGS.get_or_init(|| RwLock::new(BTreeMap::new()))
}

pub fn register_binding(binding: Arc<PluginBinding>) -> usize {
    let slot_id = NEXT_SLOT_ID.fetch_add(1, Ordering::SeqCst);
    let mut guard = bindings_map()
        .write()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    guard.insert(slot_id, binding);
    slot_id
}

pub fn unregister_binding(slot_id: usize) {
    let mut guard = bindings_map()
        .write()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    guard.remove(&slot_id);
}

pub fn dispatch_by_slot(slot_id: usize, request: &Value) -> Value {
    let binding = {
        let guard = bindings_map()
            .read()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        guard.get(&slot_id).cloned()
    };
    let Some(binding) = binding else {
        return json!({ "error": "Inactive or unloaded extension." });
    };
    dispatch_host_request(&binding, request)
}

pub fn dispatch_host_request(binding: &PluginBinding, request: &Value) -> Value {
    let op_name = request.get("op").and_then(Value::as_str).unwrap_or("");
    let lease_field = request.get("lease").and_then(Value::as_str);
    let op = match check_permission(
        &binding.extension_id,
        &binding.uses,
        op_name,
        lease_field.is_some(),
    ) {
        Ok(op) => op,
        Err(message) => return json!({ "error": message }),
    };
    execute_authorized_op(binding, op, lease_field, request)
}

fn execute_authorized_op(
    binding: &PluginBinding,
    op: HostOp,
    lease_field: Option<&str>,
    request: &Value,
) -> Value {
    let text = request.get("text").and_then(Value::as_str).unwrap_or("");
    match op {
        HostOp::Capture => {
            let max_width = request
                .get("maxWidth")
                .and_then(Value::as_f64)
                .unwrap_or(1440.0);
            let quality = request
                .get("quality")
                .and_then(Value::as_f64)
                .unwrap_or(0.7);
            match binding.services.capture(max_width, quality) {
                Ok(bytes) => json!({ "jpeg": BASE64.encode(bytes) }),
                Err(error) => json!({ "error": error }),
            }
        }
        HostOp::Settle => unit_reply(binding.services.settle()),
        HostOp::Act => {
            let name = request.get("name").and_then(Value::as_str).unwrap_or("");
            let empty = json!({});
            let arguments = request.get("arguments").unwrap_or(&empty);
            value_reply(binding.services.act(name, arguments))
        }
        HostOp::Provider => match binding.services.provider_info() {
            Ok(info) => json!({
                "available": info.available,
                "local": info.local,
                "openAI": info.open_ai
            }),
            Err(error) => json!({ "error": error }),
        },
        HostOp::Generate => {
            let empty = json!({});
            let body = request.get("body").unwrap_or(&empty);
            match binding.services.generate(body) {
                Ok(turn) => json!({ "turn": turn }),
                Err(error) => json!({ "error": error }),
            }
        }
        HostOp::Cancel => {
            binding.services.cancel_generate();
            json!({})
        }
        HostOp::Say => {
            let speaker = binding
                .speaker
                .read()
                .unwrap_or_else(std::sync::PoisonError::into_inner)
                .clone();
            if let Some(speak) = speaker {
                speak(text);
                json!({})
            } else {
                unit_reply(binding.services.say(text))
            }
        }
        HostOp::Status => match lease_field {
            Some(lease) if lease == binding.lease => {
                unit_reply(binding.services.set_provider_status(lease, text))
            }
            Some(_) => json!({ "error": "Inactive provider extension." }),
            None => unit_reply(binding.services.set_action_status(text)),
        },
        HostOp::Model => match lease_field {
            Some(lease) if lease == binding.lease => {
                value_reply(binding.services.set_provider_endpoint(lease, request))
            }
            _ => json!({ "error": "Inactive provider extension." }),
        },
        HostOp::Tasks | HostOp::Read | HostOp::Reply | HostOp::Answer => {
            value_reply(binding.services.tasks_op(op.as_str(), request))
        }
        HostOp::Handoff => {
            let field = |key: &str| {
                request
                    .get(key)
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned()
            };
            let runner = field("runner");
            if runner.is_empty() || runner != binding.extension_id {
                return json!({ "error": "Name this extension's own id in runner." });
            }
            value_reply(binding.services.handoff(HandoffRequest {
                runner,
                goal: field("goal"),
                folder: field("folder"),
                agent: field("agent"),
            }))
        }
        HostOp::Account => match binding.services.account() {
            Ok(creds) => json!({ "gateway": creds.gateway, "token": creds.token }),
            Err(error) => json!({ "error": error }),
        },
        HostOp::Log => {
            binding.services.log(&binding.extension_id, text);
            json!({})
        }
    }
}

fn unit_reply(result: Result<(), String>) -> Value {
    match result {
        Ok(()) => json!({}),
        Err(error) => json!({ "error": error }),
    }
}

fn value_reply(result: Result<Value, String>) -> Value {
    match result {
        Ok(value) => value,
        Err(error) => json!({ "error": error }),
    }
}
