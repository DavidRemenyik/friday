use serde_json::{Map, Value, json};

pub fn convert_schema(input: &Value) -> Value {
    let declared = input
        .get("type")
        .and_then(Value::as_str)
        .map(str::to_ascii_uppercase);
    let schema_type = match declared.as_deref() {
        Some(t @ ("OBJECT" | "ARRAY" | "STRING" | "NUMBER" | "INTEGER" | "BOOLEAN")) => t,
        _ if input.get("properties").is_some_and(Value::is_object) => "OBJECT",
        _ if input.get("items").is_some() => "ARRAY",
        _ => "STRING",
    };
    let mut output = Map::new();
    output.insert("type".to_owned(), Value::String(schema_type.to_owned()));
    if let Some(desc) = input.get("description").and_then(Value::as_str) {
        output.insert("description".to_owned(), Value::String(desc.to_owned()));
    }
    match schema_type {
        "STRING" => {
            if let Some(arr) = input.get("enum").and_then(Value::as_array) {
                let strings: Vec<Value> = arr
                    .iter()
                    .filter_map(|v| v.as_str().map(|s| Value::String(s.to_owned())))
                    .collect();
                if !strings.is_empty() {
                    output.insert("enum".to_owned(), Value::Array(strings));
                }
            }
        }
        "OBJECT" => {
            if let Some(props) = input.get("properties").and_then(Value::as_object) {
                let mut converted = Map::new();
                for (k, v) in props {
                    if v.is_object() {
                        converted.insert(k.clone(), convert_schema(v));
                    }
                }
                if let Some(req) = input.get("required").and_then(Value::as_array) {
                    let valid: Vec<Value> = req
                        .iter()
                        .filter_map(Value::as_str)
                        .filter(|k| props.get(*k).is_some_and(Value::is_object))
                        .map(|k| Value::String(k.to_owned()))
                        .collect();
                    if !valid.is_empty() {
                        output.insert("required".to_owned(), Value::Array(valid));
                    }
                }
                output.insert("properties".to_owned(), Value::Object(converted));
            }
        }
        "ARRAY" => {
            let empty = json!({});
            let items = input.get("items").unwrap_or(&empty);
            output.insert("items".to_owned(), convert_schema(items));
        }
        _ => {}
    }
    Value::Object(output)
}
