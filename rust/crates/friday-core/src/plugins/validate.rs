use std::collections::BTreeSet;
use std::time::Duration;

use serde_json::{Map, Value, json};

use super::clock::MIN_TICK_INTERVAL;
use super::error::PluginError;
use super::index::Listing;
use super::schema::convert_schema;

#[derive(Debug, Clone, PartialEq)]
pub struct ValidatedExtension {
    pub tools: Vec<Value>,
    pub tool_names: BTreeSet<String>,
    pub narrated: BTreeSet<String>,
    pub voice_only: BTreeSet<String>,
    pub instructions: String,
    pub tick_interval: Option<Duration>,
    pub uses: BTreeSet<String>,
}

pub fn validate_safe_segment(value: &str) -> Result<(), PluginError> {
    if value.is_empty()
        || value == "."
        || value == ".."
        || value.contains('/')
        || value.contains('\\')
        || value.contains('\0')
        || value.contains("..")
    {
        return Err(PluginError::InvalidIdentifier(value.to_owned()));
    }
    Ok(())
}

pub fn expected_tool_prefix(extension_id: &str) -> String {
    format!("{}_", extension_id.replace('-', "_"))
}

pub fn validate_describe(
    listing: &Listing,
    described: &Value,
) -> Result<ValidatedExtension, PluginError> {
    if let Some(error) = described.get("error").and_then(Value::as_str) {
        return Err(PluginError::DescribeFailed {
            name: listing.name.clone(),
            message: error.to_owned(),
        });
    }
    let uses = validate_uses(listing, described)?;
    let validated_tools = validate_tools(listing, described)?;
    let instructions = validate_instructions(listing, described)?;
    let tick_interval = validate_tick(listing, described)?;
    Ok(ValidatedExtension {
        tools: validated_tools.tools,
        tool_names: validated_tools.tool_names,
        narrated: validated_tools.narrated,
        voice_only: validated_tools.voice_only,
        instructions,
        tick_interval,
        uses,
    })
}

fn validate_uses(listing: &Listing, described: &Value) -> Result<BTreeSet<String>, PluginError> {
    let described_uses = parse_string_set(described.get("uses"), &listing.name)?;
    let listed_uses: BTreeSet<String> = listing
        .uses
        .as_deref()
        .unwrap_or(&[])
        .iter()
        .cloned()
        .collect();
    if described_uses != listed_uses {
        return Err(PluginError::UsesMismatch {
            name: listing.name.clone(),
        });
    }
    Ok(described_uses)
}

fn parse_string_set(raw: Option<&Value>, name: &str) -> Result<BTreeSet<String>, PluginError> {
    let Some(value) = raw else {
        return Ok(BTreeSet::new());
    };
    let Some(items) = value.as_array() else {
        return Err(PluginError::UsesMismatch {
            name: name.to_owned(),
        });
    };
    let mut out = BTreeSet::new();
    for item in items {
        let Some(text) = item.as_str().filter(|s| !s.is_empty()) else {
            return Err(PluginError::UsesMismatch {
                name: name.to_owned(),
            });
        };
        if !out.insert(text.to_owned()) {
            return Err(PluginError::UsesMismatch {
                name: name.to_owned(),
            });
        }
    }
    Ok(out)
}

struct ValidatedTools {
    tools: Vec<Value>,
    tool_names: BTreeSet<String>,
    narrated: BTreeSet<String>,
    voice_only: BTreeSet<String>,
}

fn validate_tools(listing: &Listing, described: &Value) -> Result<ValidatedTools, PluginError> {
    let prefix = expected_tool_prefix(&listing.id);
    let listed_set: BTreeSet<String> = listing.tools.iter().cloned().collect();
    let raw_tools = match described.get("tools") {
        None => &[][..],
        Some(Value::Array(items)) => items.as_slice(),
        Some(_) => {
            return Err(PluginError::DescribeFailed {
                name: listing.name.clone(),
                message: "describe.tools must be an array".to_owned(),
            });
        }
    };
    let mut tools = Vec::with_capacity(raw_tools.len());
    let mut declared_set = BTreeSet::new();
    let mut narrated = BTreeSet::new();
    let mut voice_only = BTreeSet::new();
    for entry in raw_tools {
        let Some(tool_name) = entry
            .get("name")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
        else {
            return Err(PluginError::UndeclaredTool {
                name: listing.name.clone(),
                tool: "unnamed".to_owned(),
            });
        };
        if !tool_name.starts_with(&prefix) {
            return Err(PluginError::InvalidToolPrefix {
                name: listing.name.clone(),
                prefix,
                tool: tool_name.to_owned(),
            });
        }
        if !declared_set.insert(tool_name.to_owned()) {
            return Err(PluginError::DuplicateTool {
                name: listing.name.clone(),
                tool: tool_name.to_owned(),
            });
        }
        if !listed_set.contains(tool_name) {
            return Err(PluginError::UndeclaredTool {
                name: listing.name.clone(),
                tool: tool_name.to_owned(),
            });
        }
        tools.push(build_tool_declaration(tool_name, entry));
        if entry.get("narrates").and_then(Value::as_bool) == Some(true) {
            narrated.insert(tool_name.to_owned());
        }
        if entry.get("voice").and_then(Value::as_bool) == Some(true) {
            voice_only.insert(tool_name.to_owned());
        }
    }
    for listed_tool in &listed_set {
        if !declared_set.contains(listed_tool) {
            return Err(PluginError::MissingListedTool {
                name: listing.name.clone(),
                tool: listed_tool.clone(),
            });
        }
    }
    Ok(ValidatedTools {
        tools,
        tool_names: declared_set,
        narrated,
        voice_only,
    })
}

fn build_tool_declaration(tool_name: &str, entry: &Value) -> Value {
    let description = entry
        .get("description")
        .and_then(Value::as_str)
        .unwrap_or(tool_name);
    let mut decl = Map::new();
    decl.insert("name".to_owned(), Value::String(tool_name.to_owned()));
    decl.insert(
        "description".to_owned(),
        Value::String(description.to_owned()),
    );
    let empty = json!({});
    let raw_params = entry.get("parameters").unwrap_or(&empty);
    let mut schema = convert_schema(raw_params);
    let has_props = schema
        .get("properties")
        .and_then(Value::as_object)
        .is_some_and(|props| !props.is_empty());
    if has_props {
        if let Some(obj) = schema.as_object_mut() {
            obj.insert("type".to_owned(), Value::String("OBJECT".to_owned()));
        }
        decl.insert("parameters".to_owned(), schema);
    }
    Value::Object(decl)
}

fn validate_instructions(listing: &Listing, described: &Value) -> Result<String, PluginError> {
    let described_text = match described.get("instructions") {
        None | Some(Value::Null) => "",
        Some(Value::String(s)) => s.as_str(),
        Some(_) => {
            return Err(PluginError::InstructionsMismatch {
                name: listing.name.clone(),
            });
        }
    };
    let listed_text = listing.instructions.as_deref().unwrap_or("");
    if described_text != listed_text {
        return Err(PluginError::InstructionsMismatch {
            name: listing.name.clone(),
        });
    }
    Ok(described_text.to_owned())
}

fn validate_tick(listing: &Listing, described: &Value) -> Result<Option<Duration>, PluginError> {
    let tick_secs = match described.get("tick") {
        None | Some(Value::Null) => 0.0,
        Some(Value::Number(n)) => n.as_f64().unwrap_or(f64::NAN),
        Some(_) => {
            return Err(PluginError::TickMismatch {
                name: listing.name.clone(),
            });
        }
    };
    if !tick_secs.is_finite() || tick_secs < 0.0 {
        return Err(PluginError::TickMismatch {
            name: listing.name.clone(),
        });
    }
    let declared_ticks = tick_secs > 0.0;
    if declared_ticks != listing.tick.unwrap_or(false) {
        return Err(PluginError::TickMismatch {
            name: listing.name.clone(),
        });
    }
    if declared_ticks {
        Ok(Some(Duration::from_secs_f64(
            tick_secs.max(MIN_TICK_INTERVAL.as_secs_f64()),
        )))
    } else {
        Ok(None)
    }
}
