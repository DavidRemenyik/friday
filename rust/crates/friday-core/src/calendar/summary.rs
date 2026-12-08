use jiff::Timestamp;
use jiff::tz::TimeZone;
use serde_json::{Map, Value, json};

use crate::connections::turns::plain_text_from_html;

use super::LastEvent;
use super::format::{parse_iana_zone, spoken};

pub(super) fn others(event: &Value) -> Vec<&Value> {
    event
        .get("attendees")
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter(|item| {
                    item.get("self").and_then(Value::as_bool) != Some(true)
                        && item.get("resource").and_then(Value::as_bool) != Some(true)
                })
                .collect()
        })
        .unwrap_or_default()
}

pub(super) fn times(
    event: &Value,
    default_zone: &TimeZone,
) -> Option<(Timestamp, Timestamp, TimeZone)> {
    let start_obj = event.get("start")?.as_object()?;
    let end_obj = event.get("end")?.as_object()?;
    let start_text = start_obj.get("dateTime")?.as_str()?;
    let end_text = end_obj.get("dateTime")?.as_str()?;
    let from: Timestamp = start_text.parse().ok()?;
    let to: Timestamp = end_text.parse().ok()?;
    let zone = start_obj
        .get("timeZone")
        .and_then(Value::as_str)
        .and_then(parse_iana_zone)
        .unwrap_or_else(|| default_zone.clone());
    Some((from, to, zone))
}

pub(super) fn summary(
    event: &Value,
    account: &str,
    default_zone: &TimeZone,
    last_event: Option<&LastEvent>,
) -> Value {
    let id = event.get("id").and_then(Value::as_str).unwrap_or("");
    let title = event
        .get("summary")
        .and_then(Value::as_str)
        .unwrap_or("(no title)");
    let mut map = Map::new();
    map.insert("id".to_owned(), json!(id));
    map.insert("account".to_owned(), json!(account));
    map.insert("title".to_owned(), json!(title));
    if let Some((start, end, zone)) = times(event, default_zone) {
        map.insert("when".to_owned(), json!(spoken(start, end, &zone)));
        let minutes = end.duration_since(start).as_secs() / 60;
        map.insert("minutes".to_owned(), json!(minutes));
    } else {
        let date = event
            .pointer("/start/date")
            .and_then(Value::as_str)
            .unwrap_or("");
        map.insert("when".to_owned(), json!(format!("all day {date}")));
    }
    let guests: Vec<String> = others(event).into_iter().map(guest_line).collect();
    if !guests.is_empty() {
        map.insert("guests".to_owned(), json!(guests));
    }
    if let Some(org) = event.get("organizer").and_then(Value::as_object)
        && org.get("self").and_then(Value::as_bool) != Some(true)
        && let Some(email) = org.get("email").and_then(Value::as_str)
    {
        let label = match org.get("displayName").and_then(Value::as_str) {
            Some(name) => format!("{name} ({email})"),
            None => email.to_owned(),
        };
        map.insert("organizer".to_owned(), json!(label));
    }
    if let Some(location) = event.get("location").and_then(Value::as_str)
        && !location.is_empty()
    {
        map.insert("location".to_owned(), json!(location));
    }
    let video = event
        .pointer("/conferenceData/entryPoints")
        .and_then(Value::as_array)
        .and_then(|entries| {
            entries.iter().find_map(|entry| {
                (entry.get("entryPointType").and_then(Value::as_str) == Some("video"))
                    .then(|| entry.get("uri").and_then(Value::as_str))
                    .flatten()
            })
        });
    if let Some(link) = event.get("hangoutLink").and_then(Value::as_str).or(video) {
        map.insert("call_link".to_owned(), json!(link));
    }
    if let Some(description) = event.get("description").and_then(Value::as_str) {
        let plain = plain_text_from_html(description);
        if !plain.is_empty() {
            let trimmed = if plain.chars().count() > 1500 {
                let prefix: String = plain.chars().take(1500).collect();
                format!("{prefix}…")
            } else {
                plain
            };
            map.insert("description".to_owned(), json!(trimmed));
        }
    }
    if let Some(last) = last_event
        && last.id == id
        && last.account == account
    {
        map.insert("last_touched".to_owned(), json!(true));
    }
    Value::Object(map)
}

fn guest_line(attendee: &Value) -> String {
    let email = attendee.get("email").and_then(Value::as_str).unwrap_or("");
    let reply = match attendee
        .get("responseStatus")
        .and_then(Value::as_str)
        .unwrap_or("")
    {
        "accepted" => "accepted",
        "declined" => "declined",
        "tentative" => "maybe",
        _ => "no reply",
    };
    let name = match attendee.get("displayName").and_then(Value::as_str) {
        Some(display) => format!("{display} ({email})"),
        None => email.to_owned(),
    };
    let org = if attendee.get("organizer").and_then(Value::as_bool) == Some(true) {
        ", organizer"
    } else {
        ""
    };
    format!("{name}, {reply}{org}")
}
