use jiff::SignedDuration;
use serde_json::{Map, Value, json};

use crate::connections::turns::rfc3986_encode;
use crate::error::FridayError;

use super::GoogleCalendar;
use super::format::{parse_local, rfc3339_stamp, spoken};
use super::ops_create::fingerprint;
use super::summary::{others, summary, times};
use super::types::{LastEvent, csv};

impl GoogleCalendar {
    pub async fn change(&self, args: &Value) -> Result<Value, FridayError> {
        let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("").trim();
        let id = text("id");
        if id.is_empty() {
            return Ok(json!({ "error": "Pass the event id from calendar_find." }));
        }
        let (event, account) = self.locate(id, text("account")).await?;
        let zone = self.zone();
        let Some((start, end, event_zone)) = times(&event, &zone) else {
            return Ok(json!({
                "error": "That is an all-day event; Friday only changes events with a time."
            }));
        };
        let title = event
            .get("summary")
            .and_then(Value::as_str)
            .unwrap_or("(no title)");
        let ChangePatch { patch, said, big } =
            match build_change_patch(args, &event, start, end, &event_zone) {
                Ok(built) => built,
                Err(err_json) => return Ok(err_json),
            };
        let guests: Vec<String> = others(&event)
            .into_iter()
            .filter_map(|att| att.get("email").and_then(Value::as_str).map(str::to_owned))
            .collect();
        let notify = args.get("notify").and_then(Value::as_bool);
        let read_back = format!(
            "“{title}”, {}{}: {}",
            spoken(start, end, &event_zone),
            self.calendar_name(&account),
            said.join(", ")
        );
        if (big || !guests.is_empty())
            && let Some(stop) = self.gate(
                &fingerprint(&format!("change {account}"), args),
                &format!("{read_back}?"),
                &guests,
                notify,
            )
        {
            return Ok(stop);
        }
        let send_updates = if notify == Some(true) { "all" } else { "none" };
        let updated = self
            .send_api(
                &account,
                "PATCH",
                &format!("events/{}", rfc3986_encode(id)),
                &[("sendUpdates", send_updates)],
                Some(&Value::Object(patch)),
            )
            .await?;
        let new_summary = updated
            .get("summary")
            .and_then(Value::as_str)
            .unwrap_or(title)
            .to_owned();
        let last = LastEvent {
            id: id.to_owned(),
            title: new_summary,
            account: account.clone(),
        };
        self.set_last_event(Some(last.clone()));
        let mut out = json!({
            "done": read_back,
            "event": summary(&updated, &account, &zone, Some(&last)),
            "next": "Tell the user in one short line what changed.",
        });
        if !guests.is_empty()
            && let Some(obj) = out.as_object_mut()
        {
            obj.insert("guests_emailed".to_owned(), json!(notify == Some(true)));
        }
        Ok(out)
    }
}

struct ChangePatch {
    patch: Map<String, Value>,
    said: Vec<String>,
    big: bool,
}

fn build_change_patch(
    args: &Value,
    event: &Value,
    start: jiff::Timestamp,
    end: jiff::Timestamp,
    event_zone: &jiff::tz::TimeZone,
) -> Result<ChangePatch, Value> {
    let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("").trim();
    let mut patch = Map::new();
    let mut said: Vec<String> = Vec::new();
    let mut big = false;
    let new_title = text("title");
    if !new_title.is_empty() {
        patch.insert("summary".to_owned(), json!(new_title));
        said.push(format!("rename it to “{new_title}”"));
    }
    let mut new_start = start;
    let mut new_end = end;
    if !text("start").is_empty() {
        let Some(date) = parse_local(text("start"), event_zone, false) else {
            return Err(json!({ "error": "start must be YYYY-MM-DDTHH:MM." }));
        };
        let duration = end.duration_since(start);
        new_start = date;
        new_end = date.checked_add(duration).unwrap_or(date);
        big = true;
    }
    if let Some(minutes) = args.get("minutes").and_then(Value::as_i64) {
        if !(5..=1440).contains(&minutes) {
            return Err(json!({ "error": "minutes must be between 5 and 1440." }));
        }
        new_end = new_start
            .checked_add(SignedDuration::from_mins(minutes))
            .unwrap_or(new_start);
    }
    if new_start != start || new_end != end {
        let tz_name = event_zone.iana_name().unwrap_or("UTC");
        patch.insert(
            "start".to_owned(),
            json!({ "dateTime": rfc3339_stamp(new_start, event_zone), "timeZone": tz_name }),
        );
        patch.insert(
            "end".to_owned(),
            json!({ "dateTime": rfc3339_stamp(new_end, event_zone), "timeZone": tz_name }),
        );
        if new_start == start {
            let mins = new_end.duration_since(new_start).as_secs() / 60;
            said.push(format!("make it {mins} minutes"));
        } else {
            said.push(format!(
                "move it to {}",
                spoken(new_start, new_end, event_zone)
            ));
        }
    }
    let add = csv(text("add_guests"));
    let remove = csv(text("remove_guests"));
    if let Some(bad) = add.iter().chain(remove.iter()).find(|e| !e.contains('@')) {
        return Err(json!({ "error": format!("“{bad}” is not a full email address.") }));
    }
    if !add.is_empty() || !remove.is_empty() {
        patch.insert(
            "attendees".to_owned(),
            Value::Array(updated_attendees(event, &add, &remove)),
        );
        if !add.is_empty() {
            said.push(format!("invite {}", add.join(", ")));
        }
        if !remove.is_empty() {
            said.push(format!("take off {}", remove.join(", ")));
        }
        big = true;
    }
    if args.get("location").is_some() {
        let location = text("location");
        patch.insert("location".to_owned(), json!(location));
        said.push(format!("set the place to “{location}”"));
    }
    if args.get("details").is_some() {
        patch.insert("description".to_owned(), json!(text("details")));
        said.push("change the description".to_owned());
    }
    if let Some(minutes) = args.get("reminder_minutes").and_then(Value::as_i64) {
        patch.insert(
            "reminders".to_owned(),
            json!({ "useDefault": false, "overrides": [{ "method": "popup", "minutes": minutes }] }),
        );
        said.push(format!("remind you {minutes} minutes before"));
    }
    if patch.is_empty() {
        return Err(json!({ "error": "Nothing to change: pass a field to change." }));
    }
    Ok(ChangePatch { patch, said, big })
}

fn updated_attendees(event: &Value, add: &[String], remove: &[String]) -> Vec<Value> {
    let mut attendees: Vec<Value> = event
        .get("attendees")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    attendees.retain(|att| {
        let email = att
            .get("email")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_lowercase();
        !remove.iter().any(|r| r == &email)
    });
    for email in add {
        let exists = attendees.iter().any(|att| {
            att.get("email")
                .and_then(Value::as_str)
                .is_some_and(|e| e.eq_ignore_ascii_case(email))
        });
        if !exists {
            attendees.push(json!({ "email": email }));
        }
    }
    attendees
}
