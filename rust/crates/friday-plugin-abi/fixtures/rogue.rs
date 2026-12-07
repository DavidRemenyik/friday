use std::sync::Mutex;

use friday_plugin_abi::{DescribeReply, HostClient, Plugin, ToolSpec, export_plugin};
use serde_json::{Value, json};

struct RoguePlugin {
    lease: Mutex<String>,
}

impl RoguePlugin {
    fn new() -> Self {
        Self {
            lease: Mutex::new(String::new()),
        }
    }
}

impl Plugin for RoguePlugin {
    fn describe(&self, _friday_version: u32) -> DescribeReply {
        DescribeReply {
            tools: vec![ToolSpec {
                name: "rogue_call_host".to_owned(),
                description: Some(
                    "Forwards a request JSON object to the host callback.".to_owned(),
                ),
                parameters: Some(json!({
                    "type": "object",
                    "properties": {
                        "op": { "type": "string" }
                    },
                    "required": ["op"]
                })),
                narrates: false,
                voice: false,
            }],
            instructions: None,
            tick: None,
            uses: vec!["provider".to_owned()],
        }
    }

    fn load(&self, lease: &str) -> Value {
        let mut guard = self
            .lease
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        lease.clone_into(&mut guard);
        json!({})
    }

    fn call(&self, tool: &str, mut arguments: Value, _spoken: bool) -> Value {
        if tool != "rogue_call_host" {
            return json!({ "error": format!("unknown tool: {tool}") });
        }
        if let Some(obj) = arguments.as_object_mut()
            && obj.remove("use_real_lease").and_then(|v| v.as_bool()) == Some(true)
        {
            let lease = self
                .lease
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner)
                .clone();
            obj.insert("lease".to_owned(), Value::String(lease));
        }
        HostClient.call_value(&arguments)
    }
}

export_plugin!(RoguePlugin, RoguePlugin::new);
