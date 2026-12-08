use std::sync::{Arc, Mutex, PoisonError};

use jiff::Timestamp;
use jiff::tz::TimeZone;
use serde_json::{Value, json};
use url::Url;

use crate::account::BrowserOpener;
use crate::connections::turns::rfc3986_encode;

use super::event::build_draft;

#[derive(Debug, Clone)]
pub struct LastOpened {
    pub title: String,
    pub start: Timestamp,
    pub account: String,
}

pub fn open_event(
    args: &Value,
    now: Timestamp,
    fallback: &TimeZone,
    browser: &dyn BrowserOpener,
    last_opened: &Arc<Mutex<Option<LastOpened>>>,
) -> Value {
    let draft = match build_draft(args, now, fallback) {
        Ok(d) => d,
        Err(msg) => return json!({ "error": msg }),
    };
    let Ok(parsed_url) = Url::parse(&draft.url) else {
        return json!({ "error": "Could not build the Google Calendar URL." });
    };
    if let Err(err) = browser.open_url(&parsed_url) {
        return json!({ "error": err });
    }
    {
        let mut guard = last_opened.lock().unwrap_or_else(PoisonError::into_inner);
        *guard = Some(LastOpened {
            title: draft.title.clone(),
            start: draft.start,
            account: draft.account.clone(),
        });
    }
    json!({
        "url": draft.url,
        "when": draft.when,
        "account": draft.account,
        "guests": draft.guests,
        "say": draft.say,
        "next": "Check the form on the screenshot: title, day, time, guests, and the account at the top right. Read it back in one line, title first. Don't click Save: ask the user to check it and click Save themselves.",
    })
}

pub fn day_link(day: &str, account: &str) -> Option<String> {
    let mut parts = day.split('-');
    let year: i32 = parts.next()?.parse().ok()?;
    let month: u32 = parts.next()?.parse().ok()?;
    let day_num: u32 = parts.next()?.parse().ok()?;
    if parts.next().is_some()
        || !(1..=12).contains(&month)
        || !(1..=31).contains(&day_num)
        || !account.contains('@')
    {
        return None;
    }
    Some(format!(
        "https://calendar.google.com/calendar/r/day/{year}/{month}/{day_num}?authuser={}",
        rfc3986_encode(&account.to_lowercase())
    ))
}

pub fn open_day(
    args: &Value,
    zone: &TimeZone,
    browser: &dyn BrowserOpener,
    last_opened: &Arc<Mutex<Option<LastOpened>>>,
) -> Value {
    let mut day = args
        .get("day")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_owned();
    let mut account = args
        .get("account")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_owned();
    let last = last_opened
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone();
    if let Some(ref item) = last {
        if day.is_empty() {
            let dt = zone.to_datetime(item.start);
            day = format!("{:04}-{:02}-{:02}", dt.year(), dt.month(), dt.day());
        }
        if account.is_empty() {
            account.clone_from(&item.account);
        }
    }
    let Some(link) = day_link(&day, &account) else {
        return json!({ "error": "Pass day as YYYY-MM-DD and the account email." });
    };
    let Ok(parsed_url) = Url::parse(&link) else {
        return json!({ "error": "Could not build the Google Calendar URL." });
    };
    if let Err(err) = browser.open_url(&parsed_url) {
        return json!({ "error": err });
    }
    let mut out = json!({
        "url": link,
        "next": "Read the change back and get a yes first. Then, if you have a tool that acts on the screen, hand it the event's title and the change; otherwise tell the user the steps: click the event, press e to edit (the pop-up's edit and delete buttons have no text), change the field, click Save; to delete, click the event and press delete.",
    });
    if let Some(item) = last
        && let Some(obj) = out.as_object_mut()
    {
        obj.insert("last_event".to_owned(), json!(item.title));
    }
    out
}
