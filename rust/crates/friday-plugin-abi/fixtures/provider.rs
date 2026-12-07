use friday_plugin_abi::{DescribeReply, HostClient, Plugin, export_plugin};
use serde_json::{Value, json};

struct LocalProviderPlugin;

impl Plugin for LocalProviderPlugin {
    fn describe(&self, _friday_version: u32) -> DescribeReply {
        DescribeReply {
            tools: Vec::new(),
            instructions: None,
            tick: None,
            uses: vec!["provider".to_owned()],
        }
    }

    fn call(&self, _tool: &str, _arguments: Value, _spoken: bool) -> Value {
        json!({ "error": "LocalProviderPlugin exposes no tools." })
    }

    fn load(&self, lease: &str) -> Value {
        HostClient.call_value(&json!({
            "op": "model",
            "lease": lease,
            "url": "http://127.0.0.1:18080/v1",
            "model": "fixture"
        }))
    }

    fn unload(&self) -> Value {
        json!({})
    }
}

export_plugin!(LocalProviderPlugin, || LocalProviderPlugin);
