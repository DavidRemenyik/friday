use serde_json::{Value, json};

use super::time::{format_local, new_uuid_v4, parse_local_datetime, valid_time};
use super::{ProactiveService, Reminder};

pub const TOOL_NAMES: &[&str] = &[
    "set_reminder",
    "list_reminders",
    "cancel_reminder",
    "nudge_history",
    "set_briefs",
];

pub fn is_proactive_tool(name: &str) -> bool {
    TOOL_NAMES.contains(&name)
}

impl ProactiveService {
    pub fn run_tool(&self, name: &str, args: &Value, now: f64) -> Option<Value> {
        let save_err = json!({ "error": "Could not save proactive settings." });
        match name {
            "set_reminder" => Some(self.tool_set_reminder(args, now, save_err)),
            "list_reminders" => Some(self.tool_list_reminders()),
            "cancel_reminder" => Some(self.tool_cancel_reminder(args, save_err)),
            "nudge_history" => Some(self.tool_nudge_history(args)),
            "set_briefs" => Some(self.tool_set_briefs(args, save_err)),
            _ => None,
        }
    }

    fn tool_set_reminder(&self, args: &Value, now: f64, save_err: Value) -> Value {
        let text = args
            .get("text")
            .and_then(Value::as_str)
            .map_or("", str::trim);
        if text.is_empty() {
            return json!({ "error": "Provide reminder text." });
        }
        let at = match parse_reminder_time(args, now) {
            Ok(ts) => ts,
            Err(err) => return err,
        };
        let repeat = match args.get("repeat").filter(|v| !v.is_null()) {
            None => "none",
            Some(v) => match v.as_str() {
                Some(r @ ("none" | "daily" | "weekly")) => r,
                _ => return json!({ "error": "Use none, daily, or weekly for repeat." }),
            },
        };
        let every_minutes = match args.get("every_minutes").filter(|v| !v.is_null()) {
            None => None,
            Some(v) => {
                if v.is_boolean() || repeat != "none" {
                    return json!({ "error": "Use positive whole minutes for every_minutes without daily or weekly repeat." });
                }
                let Some(m) = v.as_i64().filter(|&m| m > 0) else {
                    return json!({ "error": "Use positive whole minutes for every_minutes without daily or weekly repeat." });
                };
                Some(m)
            }
        };
        let prompt = match args.get("prompt").filter(|v| !v.is_null()) {
            None => false,
            Some(v) => match v.as_bool() {
                Some(b) => b,
                None => return json!({ "error": "Use true or false for prompt." }),
            },
        };
        let reminder = Reminder {
            id: new_uuid_v4(),
            text: text.to_owned(),
            at,
            repeat: repeat.to_owned(),
            every_minutes,
            prompt,
        };
        let id = reminder.id.clone();
        if self.add_reminder(reminder) {
            json!({ "id": id, "when": format_local(at, "%Y-%m-%d %H:%M") })
        } else {
            save_err
        }
    }

    fn tool_list_reminders(&self) -> Value {
        let rows: Vec<Value> = self
            .reminders()
            .into_iter()
            .map(|r| {
                let mut row = json!({
                    "id": r.id,
                    "text": r.text,
                    "when": format_local(r.at, "%Y-%m-%d %H:%M"),
                    "repeat": r.repeat,
                    "prompt": r.prompt,
                });
                if let (Some(mins), Some(obj)) = (r.every_minutes, row.as_object_mut()) {
                    obj.insert("every_minutes".to_owned(), Value::from(mins));
                }
                row
            })
            .collect();
        json!({ "reminders": rows })
    }

    fn tool_cancel_reminder(&self, args: &Value, save_err: Value) -> Value {
        let id = args.get("id").and_then(Value::as_str);
        let text = args.get("text").and_then(Value::as_str);
        let matches: Vec<Reminder> = match (id, text) {
            (Some(id), None) => self
                .reminders()
                .into_iter()
                .filter(|r| r.id == id)
                .collect(),
            (None, Some(text)) => self
                .reminders()
                .into_iter()
                .filter(|r| r.text == text)
                .collect(),
            _ => return json!({ "error": "Provide either a reminder id or its exact text." }),
        };
        let Some(first) = matches.first() else {
            return json!({ "error": "No matching reminder." });
        };
        if matches.len() > 1 {
            return json!({ "error": "Multiple reminders match; cancel by id." });
        }
        if self.cancel(&first.id) {
            json!({ "id": first.id, "cancelled": true })
        } else {
            save_err
        }
    }

    fn tool_nudge_history(&self, args: &Value) -> Value {
        let query = args
            .get("query")
            .and_then(Value::as_str)
            .map_or("", str::trim)
            .to_lowercase();
        let rows: Vec<Value> = self
            .history()
            .into_iter()
            .rev()
            .filter(|m| query.is_empty() || m.text.to_lowercase().contains(&query))
            .map(|m| {
                json!({
                    "at": format_local(m.at, "%Y-%m-%d %H:%M:%S"),
                    "kind": m.kind,
                    "text": m.text,
                })
            })
            .collect();
        json!({ "history": rows })
    }

    fn tool_set_briefs(&self, args: &Value, save_err: Value) -> Value {
        let mut settings = self.settings();
        for key in ["morning", "evening"] {
            if let Some(raw) = args.get(key).filter(|v| !v.is_null()) {
                let Some(enabled) = raw.as_bool() else {
                    return json!({ "error": format!("Use true or false for {key}.") });
                };
                if key == "morning" {
                    settings.morning_brief = enabled;
                } else {
                    settings.evening_wrap = enabled;
                }
            }
            let time_key = format!("{key}_time");
            if let Some(raw) = args.get(&time_key).filter(|v| !v.is_null()) {
                let Some(time) = raw.as_str().filter(|t| valid_time(t)) else {
                    return json!({ "error": format!("Use HH:mm for {key}_time.") });
                };
                if key == "morning" {
                    time.clone_into(&mut settings.morning_time);
                } else {
                    time.clone_into(&mut settings.evening_time);
                }
            }
        }
        if !self.update_settings(settings.clone()) {
            return save_err;
        }
        json!({
            "morning": settings.morning_brief,
            "morning_time": settings.morning_time,
            "evening": settings.evening_wrap,
            "evening_time": settings.evening_time,
        })
    }
}

fn parse_reminder_time(args: &Value, now: f64) -> Result<f64, Value> {
    let when_raw = args.get("when").filter(|v| !v.is_null());
    let in_min_raw = args.get("in_minutes").filter(|v| !v.is_null());
    match (when_raw, in_min_raw) {
        (Some(raw), None) => {
            let Some(when_str) = raw.as_str() else {
                return Err(
                    json!({ "error": "Use a valid local time in YYYY-MM-DD HH:mm format." }),
                );
            };
            let Some(ts) = parse_local_datetime(when_str) else {
                return Err(
                    json!({ "error": "Use a valid local time in YYYY-MM-DD HH:mm format." }),
                );
            };
            if ts <= now {
                return Err(json!({ "error": "The reminder time must be in the future." }));
            }
            Ok(ts)
        }
        (None, Some(raw)) => {
            if raw.is_boolean() {
                return Err(json!({ "error": "Use positive whole minutes for in_minutes." }));
            }
            let Some(minutes) = raw.as_i64().filter(|&m| m > 0) else {
                return Err(json!({ "error": "Use positive whole minutes for in_minutes." }));
            };
            #[expect(
                clippy::cast_precision_loss,
                reason = "reminder minutes fit accurately in f64"
            )]
            Ok(now + (minutes as f64) * 60.0)
        }
        _ => Err(json!({ "error": "Provide either when or in_minutes, not both." })),
    }
}
