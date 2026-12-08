use std::str::FromStr;
use std::time::Duration;

use friday_platform::{Action, Button, DisplayId, GridPoint, Input, Key, ScrollDirection};
use serde_json::{Value, json};

pub fn execute_act(
    input: &dyn Input,
    display: DisplayId,
    name: &str,
    arguments: &Value,
) -> Result<Value, String> {
    if name == "wait" {
        let secs = arg_f64(arguments, "seconds", 0.5).clamp(0.2, 5.0);
        std::thread::sleep(Duration::from_secs_f64(secs));
        return Ok(json!({ "ok": true }));
    }
    let action = parse_action(name, arguments)?;
    input.act(&action, display).map_err(|err| err.to_string())?;
    Ok(json!({ "ok": true }))
}

pub fn parse_action(name: &str, arguments: &Value) -> Result<Action, String> {
    match name {
        "click" | "double_click" | "right_click" => {
            let at = point(arguments, "x", "y")?;
            let button = if name == "right_click" {
                Button::Right
            } else {
                Button::Left
            };
            let count = if name == "double_click" { 2 } else { 1 };
            Ok(Action::Click { at, button, count })
        }
        "move" => Ok(Action::Move {
            to: point(arguments, "x", "y")?,
        }),
        "drag_and_drop" => Ok(Action::Drag {
            from: point(arguments, "start_x", "start_y")?,
            to: point(arguments, "end_x", "end_y")?,
        }),
        "type" => {
            let mut text = arguments
                .get("text")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned();
            if arguments.get("press_enter").and_then(Value::as_bool) == Some(true) {
                text.push('\n');
            }
            Ok(Action::Type { text })
        }
        "hotkey" => {
            let raw_keys = arguments
                .get("keys")
                .and_then(Value::as_array)
                .ok_or_else(|| "hotkey requires a keys array.".to_owned())?;
            let mut keys = Vec::with_capacity(raw_keys.len());
            for item in raw_keys {
                let raw = item
                    .as_str()
                    .ok_or_else(|| "hotkey keys must be strings.".to_owned())?;
                let parsed = Key::from_str(raw).map_err(|err| err.to_string())?;
                keys.push(parsed);
            }
            Ok(Action::Hotkey { keys })
        }
        "scroll" => {
            let at = point(arguments, "x", "y")?;
            let direction = match arguments
                .get("direction")
                .and_then(Value::as_str)
                .unwrap_or("down")
            {
                "up" => ScrollDirection::Up,
                "left" => ScrollDirection::Left,
                "right" => ScrollDirection::Right,
                _ => ScrollDirection::Down,
            };
            let raw = arg_f64(arguments, "magnitude_in_wheel_clicks", 3.0).clamp(1.0, 100.0);
            #[expect(
                clippy::cast_possible_truncation,
                clippy::cast_sign_loss,
                reason = "raw is clamped to 1.0..=100.0"
            )]
            let clicks = raw.round() as u32;
            Ok(Action::Scroll {
                at,
                direction,
                clicks: clicks.max(1),
            })
        }
        _ => Err(format!("There is no action called {name}.")),
    }
}

fn point(arguments: &Value, x_key: &str, y_key: &str) -> Result<GridPoint, String> {
    let x = arg_f64(arguments, x_key, 0.0);
    let y = arg_f64(arguments, y_key, 0.0);
    GridPoint::new(x, y).ok_or_else(|| format!("Invalid coordinates ({x_key}, {y_key})."))
}

fn arg_f64(arguments: &Value, key: &str, default: f64) -> f64 {
    arguments
        .get(key)
        .and_then(Value::as_f64)
        .unwrap_or(default)
}
