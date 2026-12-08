use std::str::FromStr as _;
use std::sync::Mutex;

use friday_platform::{Action, DisplayId, Input, Key, PlatformError, UnknownKey};
use serde_json::{Value, json};

pub fn parse_key_chord(keys: &str) -> Result<Vec<Key>, UnknownKey> {
    let trimmed = keys.trim();
    if trimmed.is_empty() {
        return Err(UnknownKey(String::new()));
    }
    let mut parsed = Vec::new();
    for part in trimmed.split('+') {
        let token = part.trim();
        if token.is_empty() {
            return Err(UnknownKey(keys.to_owned()));
        }
        parsed.push(Key::from_str(token)?);
    }
    Ok(parsed)
}

pub fn run_type_text(input: &dyn Input, display: DisplayId, args: &Value) -> Value {
    let text = args.get("text").and_then(Value::as_str).unwrap_or("");
    if text.is_empty() {
        return json!({ "error": "Provide text to type." });
    }
    match input.act(
        &Action::Type {
            text: text.to_owned(),
        },
        display,
    ) {
        Ok(()) => json!({ "ok": true, "typed": text.len() }),
        Err(err) => json!({ "error": err.to_string() }),
    }
}

pub fn run_press_keys(input: &dyn Input, display: DisplayId, args: &Value) -> Value {
    let raw = args.get("keys").and_then(Value::as_str).unwrap_or("");
    let keys = match parse_key_chord(raw) {
        Ok(keys) => keys,
        Err(err) => return json!({ "error": err.to_string() }),
    };
    match input.act(&Action::Hotkey { keys }, display) {
        Ok(()) => json!({ "ok": true, "keys": raw }),
        Err(err) => json!({ "error": err.to_string() }),
    }
}

#[derive(Default)]
struct FixtureDesktop {
    field: String,
    selected_all: bool,
    launcher_open: bool,
    launcher_query: String,
    modifiers_stuck: bool,
}

struct FixtureInput {
    state: Mutex<FixtureDesktop>,
}

impl Input for FixtureInput {
    fn act(&self, action: &Action, _display: DisplayId) -> Result<(), PlatformError> {
        let mut st = self
            .state
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        match action {
            Action::Hotkey { keys } => {
                let is_select_all = keys.as_slice() == [Key::Super, Key::Char('a')]
                    || keys.as_slice() == [Key::Control, Key::Char('a')];
                let is_launcher = keys.as_slice() == [Key::Super, Key::Space];
                if is_select_all {
                    st.selected_all = true;
                } else if is_launcher {
                    st.launcher_open = true;
                    st.launcher_query.clear();
                } else if keys.as_slice() == [Key::Escape] {
                    st.launcher_open = false;
                }
                st.modifiers_stuck = false;
            }
            Action::Type { text } => {
                if st.launcher_open {
                    st.launcher_query.push_str(text);
                } else if st.selected_all {
                    st.field.clone_from(text);
                    st.selected_all = false;
                } else {
                    st.field.push_str(text);
                }
            }
            _ => {}
        }
        Ok(())
    }
}

pub fn selftest() -> bool {
    if parse_key_chord("").is_ok()
        || parse_key_chord("command+notakey").is_ok()
        || parse_key_chord("command+a").ok().as_deref() != Some(&[Key::Super, Key::Char('a')])
        || parse_key_chord("ctrl+shift+tab").ok().as_deref()
            != Some(&[Key::Control, Key::Shift, Key::Tab])
        || parse_key_chord("command+space").ok().as_deref() != Some(&[Key::Super, Key::Space])
        || parse_key_chord("escape").ok().as_deref() != Some(&[Key::Escape])
    {
        return false;
    }

    let fixture = FixtureInput {
        state: Mutex::new(FixtureDesktop {
            field: "old text".to_owned(),
            ..FixtureDesktop::default()
        }),
    };
    let display = DisplayId(0);
    if run_press_keys(&fixture, display, &json!({ "keys": "command+a" })).get("ok")
        != Some(&json!(true))
    {
        return false;
    }
    if run_type_text(&fixture, display, &json!({ "text": "Hello World" })).get("ok")
        != Some(&json!(true))
    {
        return false;
    }
    let field_after = fixture
        .state
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .field
        .clone();
    if field_after != "Hello World" {
        return false;
    }
    if run_press_keys(&fixture, display, &json!({ "keys": "command+space" })).get("ok")
        != Some(&json!(true))
    {
        return false;
    }
    if run_type_text(&fixture, display, &json!({ "text": "Chrome" })).get("ok")
        != Some(&json!(true))
    {
        return false;
    }
    let (opened, query, stuck) = {
        let st = fixture
            .state
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        (
            st.launcher_open,
            st.launcher_query.clone(),
            st.modifiers_stuck,
        )
    };
    if run_press_keys(&fixture, display, &json!({ "keys": "escape" })).get("ok")
        != Some(&json!(true))
    {
        return false;
    }
    let closed_after_esc = !fixture
        .state
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .launcher_open;

    opened && query == "Chrome" && !stuck && closed_after_esc
}
