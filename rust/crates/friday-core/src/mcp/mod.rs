pub mod activity;
pub mod selftest;
pub mod tools;

use std::io::{BufRead, Write};
use std::sync::Arc;

use serde_json::{Map, Value, json};

use crate::home::FridayHome;
use crate::log::Log;
use crate::memory::Memory;

pub use selftest::selftest;
pub use tools::{McpToolSpec, TOOLS, tool_schemas};

pub const PROTOCOL_CURRENT: &str = "2026-07-28";
pub const PROTOCOL_LEGACY: &[&str] = &[
    "2025-11-25",
    "2025-06-18",
    "2025-03-26",
    "2024-11-05",
    "2024-10-07",
];
pub const META_PREFIX: &str = "io.modelcontextprotocol/";
pub const SERVER_NAME: &str = "friday";
pub const SERVER_VERSION: &str = "1.0.0";

fn server_identity() -> Value {
    json!({ "name": SERVER_NAME, "version": SERVER_VERSION })
}

fn failure(id: &Value, code: i64, message: &str) -> Value {
    json!({
        "jsonrpc": "2.0",
        "id": id,
        "error": { "code": code, "message": message },
    })
}

fn success(id: &Value, mut result: Map<String, Value>, modern: bool) -> Value {
    if modern {
        let mut meta = Map::new();
        meta.insert(format!("{META_PREFIX}serverInfo"), server_identity());
        result.insert("_meta".to_owned(), Value::Object(meta));
        result.insert(
            "resultType".to_owned(),
            Value::String("complete".to_owned()),
        );
    }
    json!({
        "jsonrpc": "2.0",
        "id": id,
        "result": Value::Object(result),
    })
}

pub fn frame(object: &Value) -> Result<Vec<u8>, serde_json::Error> {
    let mut bytes = serde_json::to_vec(object)?;
    bytes.push(b'\n');
    Ok(bytes)
}

#[derive(Debug)]
pub struct McpServer {
    home: FridayHome,
    memory: Arc<Memory>,
    initialized: bool,
}

impl McpServer {
    pub fn new(home: FridayHome) -> Self {
        let memory = Arc::new(Memory::new(home.path()));
        Self {
            home,
            memory,
            initialized: false,
        }
    }

    pub fn with_memory(home: FridayHome, memory: Arc<Memory>) -> Self {
        Self {
            home,
            memory,
            initialized: false,
        }
    }

    pub fn handle_line(&mut self, line: &str) -> Option<Value> {
        let Ok(raw) = serde_json::from_str::<Value>(line) else {
            return Some(failure(&Value::Null, -32700, "Parse error"));
        };
        let Some(request) = raw.as_object() else {
            return Some(failure(&Value::Null, -32600, "Invalid request"));
        };
        if request.get("jsonrpc").and_then(Value::as_str) != Some("2.0") {
            return Some(failure(&Value::Null, -32600, "Invalid request"));
        }
        let Some(method) = request.get("method").and_then(Value::as_str) else {
            return Some(failure(&Value::Null, -32600, "Invalid request"));
        };
        let id = request.get("id")?.clone();
        if !(id.is_string() || id.is_number()) {
            return Some(failure(&Value::Null, -32600, "Invalid request ID"));
        }
        let params = match request.get("params") {
            None => Map::new(),
            Some(Value::Object(obj)) => obj.clone(),
            Some(_) => return Some(failure(&id, -32602, "Expected an object for params")),
        };

        let meta_key = format!("{META_PREFIX}protocolVersion");
        let version = params
            .get("_meta")
            .and_then(Value::as_object)
            .and_then(|meta| meta.get(&meta_key));
        let modern = version.is_some() || method == "server/discover";

        if let Some(ver) = version
            && ver.as_str() != Some(PROTOCOL_CURRENT)
        {
            return Some(json!({
                "jsonrpc": "2.0",
                "id": id,
                "error": {
                    "code": -32022,
                    "message": "Unsupported protocol version",
                    "data": {
                        "requested": ver,
                        "supported": [PROTOCOL_CURRENT],
                    },
                },
            }));
        }

        let capabilities = json!({ "tools": {} });
        match method {
            "server/discover" => {
                let mut res = Map::new();
                res.insert("supportedVersions".to_owned(), json!([PROTOCOL_CURRENT]));
                res.insert("capabilities".to_owned(), capabilities);
                Some(success(&id, res, modern))
            }
            "initialize" if !modern => {
                let Some(offered) = params.get("protocolVersion").and_then(Value::as_str) else {
                    return Some(failure(&id, -32602, "Expected a string protocolVersion"));
                };
                self.initialized = true;
                let chosen = if PROTOCOL_LEGACY.contains(&offered) {
                    offered
                } else {
                    PROTOCOL_LEGACY.first().copied().unwrap_or("2025-11-25")
                };
                let mut res = Map::new();
                res.insert(
                    "protocolVersion".to_owned(),
                    Value::String(chosen.to_owned()),
                );
                res.insert("capabilities".to_owned(), capabilities);
                res.insert("serverInfo".to_owned(), server_identity());
                Some(success(&id, res, false))
            }
            "ping" if !modern => Some(success(&id, Map::new(), false)),
            "tools/list" | "tools/call" => {
                if version.is_none() && !self.initialized {
                    return Some(failure(
                        &id,
                        -32600,
                        "Initialize first or supply the current protocol version in _meta",
                    ));
                }
                if method == "tools/list" {
                    if params.get("cursor").is_some_and(|v| !v.is_null()) {
                        return Some(failure(&id, -32602, "Invalid cursor"));
                    }
                    let mut res = Map::new();
                    res.insert("tools".to_owned(), Value::Array(tools::tool_schemas()));
                    return Some(success(&id, res, modern));
                }
                Some(self.handle_tool_call(&id, &params, modern))
            }
            _ => Some(failure(&id, -32601, "Method not found")),
        }
    }

    fn handle_tool_call(&self, id: &Value, params: &Map<String, Value>, modern: bool) -> Value {
        let Some(name) = params.get("name").and_then(Value::as_str) else {
            return failure(id, -32602, "Missing or unknown tool name");
        };
        let Some(tool) = tools::find_tool(name) else {
            return failure(id, -32602, "Missing or unknown tool name");
        };
        let args = match params.get("arguments") {
            None => Map::new(),
            Some(Value::Object(obj)) => obj.clone(),
            Some(_) => return failure(id, -32602, &format!("Invalid arguments for {name}")),
        };
        if !tools::validate_arguments(tool, &args) {
            return failure(id, -32602, &format!("Invalid arguments for {name}"));
        }
        match tools::call_tool(&self.home, &self.memory, name, &args) {
            Ok(result) => {
                let text = serde_json::to_string(&result).unwrap_or_else(|_| "{}".to_owned());
                let mut payload = Map::new();
                payload.insert(
                    "content".to_owned(),
                    json!([{ "type": "text", "text": text }]),
                );
                if modern {
                    payload.insert("structuredContent".to_owned(), result);
                }
                success(id, payload, modern)
            }
            Err(err) => {
                let mut payload = Map::new();
                payload.insert(
                    "content".to_owned(),
                    json!([{ "type": "text", "text": err }]),
                );
                payload.insert("isError".to_owned(), Value::Bool(true));
                success(id, payload, modern)
            }
        }
    }

    pub fn run_stdio<R: BufRead, W: Write>(&mut self, reader: R, mut writer: W) -> i32 {
        for line_result in reader.lines() {
            let Ok(line) = line_result else {
                break;
            };
            if let Some(reply) = self.handle_line(&line) {
                let Ok(bytes) = frame(&reply) else {
                    Log::write("mcp: failed to serialize response");
                    return 1;
                };
                if let Err(err) = writer.write_all(&bytes).and_then(|()| writer.flush()) {
                    Log::write(&format!("mcp: stdout closed: {err}"));
                    return 1;
                }
            }
        }
        0
    }
}

pub fn run_cli(home: FridayHome) -> i32 {
    Log::init(&home);
    let stdin = std::io::stdin();
    let stdout = std::io::stdout();
    let mut server = McpServer::new(home);
    server.run_stdio(stdin.lock(), stdout.lock())
}
