use jiff::tz::TimeZone;
use jiff::{SignedDuration, Timestamp};
use serde_json::{Map, Value, json};

use crate::connections::turns::rfc3986_encode;

use super::format::{
    compact_stamp, is_email, parse_iana_zone, parse_local, say, spoken, zone_identifier,
};

#[derive(Debug, Clone)]
pub struct BuiltDraft {
    pub url: String,
    pub when: String,
    pub account: String,
    pub guests: Vec<String>,
    pub start: Timestamp,
    pub end: Timestamp,
    pub title: String,
    pub zone_name: String,
    pub zone: TimeZone,
    pub say: String,
    pub details: Option<String>,
    pub location: Option<String>,
}

impl BuiltDraft {
    pub fn to_json(&self) -> Value {
        let mut map = Map::new();
        map.insert("url".to_owned(), json!(self.url));
        map.insert("when".to_owned(), json!(self.when));
        map.insert("account".to_owned(), json!(self.account));
        map.insert("guests".to_owned(), json!(self.guests));
        map.insert("title".to_owned(), json!(self.title));
        map.insert("zone".to_owned(), json!(self.zone_name));
        map.insert("say".to_owned(), json!(self.say));
        if let Some(details) = &self.details {
            map.insert("details".to_owned(), json!(details));
        }
        if let Some(location) = &self.location {
            map.insert("location".to_owned(), json!(location));
        }
        Value::Object(map)
    }
}

pub fn build_draft(
    args: &Value,
    now: Timestamp,
    fallback: &TimeZone,
) -> Result<BuiltDraft, String> {
    let text = |key: &str| {
        args.get(key)
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_owned()
    };
    let title = text("title");
    if title.is_empty() {
        return Err("Give the event a title.".to_owned());
    }
    let account = text("account").to_lowercase();
    if !is_email(&account) {
        return Err(
            "account must be the full email of the Google account, for example name@example.com."
                .to_owned(),
        );
    }
    let zone_name = text("time_zone");
    let zone = if zone_name.is_empty() {
        fallback.clone()
    } else {
        parse_iana_zone(&zone_name).ok_or_else(|| {
            format!("Unknown time_zone {zone_name}. Use an IANA name such as Europe/London.")
        })?
    };
    let start = parse_local(&text("start"), &zone, true)
        .ok_or_else(|| "start must be a local time like 2026-12-07T15:00.".to_owned())?;
    let min_start = now
        .checked_sub(SignedDuration::from_secs(300))
        .unwrap_or(now);
    if start <= min_start {
        return Err(format!(
            "That start time is in the past: {}. Check the date.",
            spoken(start, start, &zone)
        ));
    }
    let minutes = parse_minutes(args).unwrap_or(30);
    if !(5..=1440).contains(&minutes) {
        return Err("minutes must be between 5 and 1440.".to_owned());
    }
    let end = start
        .checked_add(SignedDuration::from_mins(minutes))
        .map_err(|_| "start time out of range.".to_owned())?;
    let guests = parse_guests(args);
    if let Some(bad) = guests.iter().find(|g| !is_email(g)) {
        return Err(format!(
            "“{bad}” is not a full email address. Read the guest's address from the email thread or memory, or ask the user."
        ));
    }
    let details = text("details");
    let location = text("location");
    let zone_id = zone_identifier(&zone);
    let url = build_event_url(
        &account, &title, start, end, &zone, &zone_id, &guests, &details, &location,
    );
    let when = spoken(start, end, &zone);
    let say_line = say(&title, start, end, &zone, fallback, &guests);
    Ok(BuiltDraft {
        url,
        when,
        account,
        guests,
        start,
        end,
        title,
        zone_name: zone_id,
        zone,
        say: say_line,
        details: (!details.is_empty()).then_some(details),
        location: (!location.is_empty()).then_some(location),
    })
}

#[expect(
    clippy::too_many_arguments,
    reason = "private URL formatter mirroring Google Calendar eventedit query parameters"
)]
fn build_event_url(
    account: &str,
    title: &str,
    start: Timestamp,
    end: Timestamp,
    zone: &TimeZone,
    zone_id: &str,
    guests: &[String],
    details: &str,
    location: &str,
) -> String {
    let dates = format!(
        "{}/{}",
        compact_stamp(start, zone),
        compact_stamp(end, zone)
    );
    let mut query: Vec<(&str, String)> = vec![
        ("authuser", account.to_owned()),
        ("text", title.to_owned()),
        ("dates", dates),
        ("ctz", zone_id.to_owned()),
    ];
    if !guests.is_empty() {
        let joined = guests
            .iter()
            .map(|g| rfc3986_encode(g))
            .collect::<Vec<_>>()
            .join(",");
        query.push(("add", joined));
    }
    if !details.is_empty() {
        query.push(("details", details.to_owned()));
    }
    if !location.is_empty() {
        query.push(("location", location.to_owned()));
    }
    let encoded_query = query
        .iter()
        .map(|(k, v)| {
            let encoded = if *k == "add" {
                v.clone()
            } else {
                rfc3986_encode(v)
            };
            format!("{k}={encoded}")
        })
        .collect::<Vec<_>>()
        .join("&");
    format!("https://calendar.google.com/calendar/r/eventedit?{encoded_query}")
}

pub fn build(args: &Value, now: Timestamp, fallback: &TimeZone) -> Value {
    match build_draft(args, now, fallback) {
        Ok(draft) => draft.to_json(),
        Err(msg) => json!({ "error": msg }),
    }
}

fn parse_minutes(args: &Value) -> Option<i64> {
    let val = args.get("minutes")?;
    val.as_i64()
        .or_else(|| val.as_str().and_then(|s| s.trim().parse::<i64>().ok()))
}

fn parse_guests(args: &Value) -> Vec<String> {
    let raw: Vec<String> = match args.get("guests") {
        Some(Value::Array(items)) => items
            .iter()
            .filter_map(Value::as_str)
            .map(str::to_owned)
            .collect(),
        Some(Value::String(s)) => s.split(',').map(str::to_owned).collect(),
        _ => Vec::new(),
    };
    raw.into_iter()
        .map(|s| s.trim().to_lowercase())
        .filter(|s| !s.is_empty())
        .collect()
}
