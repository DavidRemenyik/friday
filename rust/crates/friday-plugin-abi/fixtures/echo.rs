use friday_plugin_abi::{DescribeReply, Plugin, ToolSpec, export_plugin};
use serde_json::{Value, json};

struct EchoPlugin;

impl Plugin for EchoPlugin {
    fn describe(&self, _friday_version: u32) -> DescribeReply {
        DescribeReply {
            tools: vec![ToolSpec {
                name: "echo_say".to_owned(),
                description: Some("Repeat text.".to_owned()),
                parameters: Some(json!({
                    "type": "object",
                    "properties": {
                        "text": { "type": "string" }
                    },
                    "required": ["text"]
                })),
                narrates: false,
                voice: false,
            }],
            instructions: Some("Use echo_say to repeat text.".to_owned()),
            tick: Some(60.0),
            uses: Vec::new(),
        }
    }

    fn call(&self, tool: &str, arguments: Value, _spoken: bool) -> Value {
        if tool != "echo_say" {
            return json!({ "error": format!("unknown tool: {tool}") });
        }
        let text = arguments
            .get("text")
            .and_then(Value::as_str)
            .unwrap_or_default();
        json!({ "said": text.to_uppercase() })
    }

    fn tick(&self) -> Value {
        json!({ "note": "Echo ticked" })
    }
}

export_plugin!(EchoPlugin, || EchoPlugin);
