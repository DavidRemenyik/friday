use std::sync::Arc;
use std::time::{Duration, SystemTime};

use jiff::Timestamp;
use jiff::tz::TimeZone;
use serde_json::{Value, json};

use crate::connections::turns::UserTurns;
use crate::home::FridayHome;
use crate::secrets::Secrets;

use super::GoogleCalendar;
use super::event::build;
use super::format::parse_local;

pub(super) fn check(ok: &mut bool, prefix: &str, cond: bool, label: &str) {
    println!("{prefix}: {} {label}", if cond { "ok" } else { "FAILED" });
    *ok = *ok && cond;
}

pub fn calendar_selftest() -> bool {
    let mut ok = true;
    let Ok(london) = TimeZone::get("Europe/London") else {
        return false;
    };
    let Ok(now) = "2026-12-02T10:30:00Z".parse::<Timestamp>() else {
        return false;
    };
    let base = json!({
        "title": "Intro: Ada + Sam",
        "start": "2026-12-07T15:00",
        "guests": "Sam@Example.com, second@example.org",
        "account": "me@example.com",
    });
    let a = build(&base, now, &london);
    let link = a.get("url").and_then(Value::as_str).unwrap_or("");
    check(
        &mut ok,
        "calendar",
        link.starts_with(
            "https://calendar.google.com/calendar/r/eventedit?authuser=me%40example.com&",
        ),
        &format!("account picked by authuser: {link}"),
    );
    check(
        &mut ok,
        "calendar",
        link.contains("dates=20261207T150000%2F20261207T153000"),
        "30 minutes by default, local time",
    );
    check(
        &mut ok,
        "calendar",
        link.contains("ctz=Europe%2FLondon"),
        "time zone passed",
    );
    check(
        &mut ok,
        "calendar",
        link.contains("text=Intro%3A%20Ada%20%2B%20Sam"),
        "title encoded, plus kept as plus",
    );
    check(
        &mut ok,
        "calendar",
        link.contains("add=sam%40example.com,second%40example.org"),
        "guests lowercased, comma separated",
    );
    check(
        &mut ok,
        "calendar",
        a.get("when").and_then(Value::as_str)
            == Some("Monday 7 December 2026, 15:00 to 15:30, Europe/London time"),
        "read-back",
    );
    verify_dst_and_refusals(&mut ok, &base, now, &london);
    ok
}

fn verify_dst_and_refusals(ok: &mut bool, base: &Value, now: Timestamp, london: &TimeZone) {
    let mut summer = base.clone();
    if let Some(m) = summer.as_object_mut() {
        m.insert("start".to_owned(), json!("2027-03-28T00:30"));
        m.insert("minutes".to_owned(), json!(120));
    }
    let b = build(&summer, now, london);
    check(
        ok,
        "calendar",
        b.get("url")
            .and_then(Value::as_str)
            .is_some_and(|u| u.contains("dates=20270328T003000%2F20270328T033000")),
        "across the clock change ends at 03:30 local",
    );
    let mut ny = base.clone();
    if let Some(m) = ny.as_object_mut() {
        m.insert("time_zone".to_owned(), json!("America/New_York"));
        m.insert("start".to_owned(), json!("2026-12-07T10:00"));
    }
    check(
        ok,
        "calendar",
        build(&ny, now, london)
            .get("url")
            .and_then(Value::as_str)
            .is_some_and(|u| u.contains("ctz=America%2FNew_York")),
        "named time zone wins",
    );
    for (field, val, label) in [
        ("start", "2026-12-01T15:00", "past start refused"),
        ("guests", "Sam", "name without address refused"),
        ("account", "", "account required"),
        ("start", "Monday 3pm", "spoken date refused"),
        ("time_zone", "London", "unknown zone refused"),
    ] {
        let mut copy = base.clone();
        if let Some(m) = copy.as_object_mut() {
            m.insert(field.to_owned(), json!(val));
        }
        check(
            ok,
            "calendar",
            build(&copy, now, london).get("error").is_some(),
            label,
        );
    }
    let mut no_guests = base.clone();
    if let Some(m) = no_guests.as_object_mut() {
        m.insert("guests".to_owned(), json!(""));
    }
    check(
        ok,
        "calendar",
        !build(&no_guests, now, london)
            .get("url")
            .and_then(Value::as_str)
            .unwrap_or("")
            .contains("add="),
        "no guests, no add",
    );
}

pub async fn google_calendar_live_selftest(home: &FridayHome) -> bool {
    let secrets = Arc::new(Secrets::for_home(home, false));
    let turns = Arc::new(UserTurns::new());
    let cal = GoogleCalendar::new(secrets, Arc::clone(&turns), None);
    let accounts = cal.accounts();
    let Some(account) = accounts.first() else {
        println!("google-calendar-live: not connected");
        return false;
    };
    let mut ok = true;
    let zone = cal.zone();
    let tomorrow_ts = cal
        .now_ts()
        .checked_add(jiff::SignedDuration::from_secs(86_400))
        .unwrap_or(cal.now_ts());
    let dt = zone.to_datetime(tomorrow_ts);
    let tomorrow = format!("{:04}-{:02}-{:02}", dt.year(), dt.month(), dt.day());
    let Some(start) = parse_local(&format!("{tomorrow}T09:00"), &zone, false) else {
        return false;
    };
    let created = match cal.insert_for_test("Friday test", start, 30, account).await {
        Ok(ev) => ev,
        Err(err) => {
            println!("google-calendar-live: could not create the test event: {err}");
            return false;
        }
    };
    let id = created
        .get("id")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned();
    check(
        &mut ok,
        "google-calendar-live",
        !id.is_empty(),
        "test event created",
    );
    let found = cal
        .run(
            "calendar_find",
            &json!({ "query": "Friday test", "day": tomorrow }),
        )
        .await;
    check(
        &mut ok,
        "google-calendar-live",
        found
            .get("events")
            .and_then(Value::as_array)
            .is_some_and(|a| {
                a.iter()
                    .any(|e| e.get("id").and_then(Value::as_str) == Some(id.as_str()))
            }),
        "found by title and day",
    );
    let renamed = cal
        .run(
            "calendar_change",
            &json!({ "id": id, "title": "Friday test renamed" }),
        )
        .await;
    check(
        &mut ok,
        "google-calendar-live",
        renamed.get("done").is_some(),
        "renamed at once",
    );
    let mv = json!({ "id": id, "start": format!("{tomorrow}T10:00") });
    verify_live_move_and_delete(&mut ok, &cal, &turns, &id, &mv).await;
    ok
}

async fn verify_live_move_and_delete(
    ok: &mut bool,
    cal: &GoogleCalendar,
    turns: &UserTurns,
    id: &str,
    mv: &Value,
) {
    let ask = cal.run("calendar_change", mv).await;
    check(
        ok,
        "google-calendar-live",
        ask.get("ask").is_some(),
        "move asks first",
    );
    turns.heard_at(SystemTime::now() + Duration::from_millis(1));
    let moved = cal.run("calendar_change", mv).await;
    check(
        ok,
        "google-calendar-live",
        moved
            .pointer("/event/when")
            .and_then(Value::as_str)
            .is_some_and(|w| w.contains("10:00 to 10:30")),
        "moved to 10:00, still 30 minutes",
    );
    let last = cal.run("calendar_find", &json!({ "last": true })).await;
    check(
        ok,
        "google-calendar-live",
        last.pointer("/events/0/id").and_then(Value::as_str) == Some(id),
        "\"change it\" finds it",
    );
    let _ask_del = cal.run("calendar_delete", &json!({ "id": id })).await;
    turns.heard_at(SystemTime::now() + Duration::from_millis(2));
    let deleted = cal.run("calendar_delete", &json!({ "id": id })).await;
    check(
        ok,
        "google-calendar-live",
        deleted.get("done").is_some(),
        "deleted",
    );
}
