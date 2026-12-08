use std::collections::BTreeMap;
use std::sync::PoisonError;
use std::time::Duration;

use serde_json::{Value, json};

use crate::connections::turns::UserTurns;

use super::GoogleCalendar;
use super::browser::day_link;
use super::selftest::check;
use super::selftest_http::ManualClock;
use super::selftest_mock::{CalendarMockServer, MockState};

pub(super) async fn verify_guests_delete_and_disconnect(
    ok: &mut bool,
    cal: &GoogleCalendar,
    server: &CalendarMockServer,
    clock: &ManualClock,
    turns: &UserTurns,
) {
    let say = || {
        let t = clock.advance(Duration::from_secs(1));
        turns.heard_at(t);
        clock.advance(Duration::from_secs(1));
    };
    verify_guest_details(ok, cal).await;
    let push = json!({ "id": "sam", "start": "2026-12-07T15:30" });
    let ask = cal.run("calendar_change", &push).await;
    check(
        ok,
        "google-calendar",
        ask.get("ask")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("sam@example.net")),
        "the question names the guest",
    );
    say();
    let no_ans = cal.run("calendar_change", &push).await;
    check(
        ok,
        "google-calendar",
        no_ans.get("done").is_none() && no_ans.get("error").is_some(),
        "with a guest it needs notify before saving",
    );
    let pushed = cal
        .run(
            "calendar_change",
            &json!({ "id": "sam", "start": "2026-12-07T15:30", "notify": false }),
        )
        .await;
    check(
        ok,
        "google-calendar",
        pushed.get("done").is_some(),
        "a no saves without emailing Sam",
    );
    let rename_guests = cal
        .run(
            "calendar_change",
            &json!({ "id": "sam", "title": "Coffee" }),
        )
        .await;
    check(
        ok,
        "google-calendar",
        rename_guests.get("ask").is_some(),
        "even a rename asks when there are guests",
    );

    let del = cal.run("calendar_delete", &json!({ "id": "gym" })).await;
    check(
        ok,
        "google-calendar",
        del.get("ask").is_some(),
        "delete asks first",
    );
    say();
    let deleted = cal.run("calendar_delete", &json!({ "id": "gym" })).await;
    let gym_gone = server
        .state
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .events
        .get("ada@example.com")
        .is_some_and(|m| !m.contains_key("gym"));
    check(
        ok,
        "google-calendar",
        deleted.get("done").is_some() && gym_gone,
        "deleted after a yes",
    );

    verify_disconnect_and_day_link(ok, cal).await;
}

async fn verify_guest_details(ok: &mut bool, cal: &GoogleCalendar) {
    let by_person = cal
        .run(
            "calendar_find",
            &json!({ "guest": "sam", "day": "2026-12-07" }),
        )
        .await;
    let details = by_person
        .pointer("/events/0")
        .cloned()
        .unwrap_or(Value::Null);
    check(
        ok,
        "google-calendar",
        details.get("id").and_then(Value::as_str) == Some("sam"),
        "found by guest name",
    );
    check(
        ok,
        "google-calendar",
        details.get("guests") == Some(&json!(["Sam (sam@example.net), maybe, organizer"]))
            && details.get("organizer") == Some(&json!("Sam (sam@example.net)")),
        "guests carry name, email and reply",
    );
    check(
        ok,
        "google-calendar",
        details.get("location") == Some(&json!("Monmouth, Borough"))
            && details.get("call_link") == Some(&json!("https://meet.google.com/abc-defg-hij")),
        "location and call link",
    );
    check(
        ok,
        "google-calendar",
        details.get("description") == Some(&json!("Agenda:\nQ1 plan & budget")),
        "description as plain text",
    );
}

async fn verify_disconnect_and_day_link(ok: &mut bool, cal: &GoogleCalendar) {
    let several = cal
        .run("calendar_find", &json!({ "day": "2026-12-07" }))
        .await;
    check(
        ok,
        "google-calendar",
        several
            .get("events")
            .and_then(Value::as_array)
            .map(Vec::len)
            == Some(2)
            && several.get("note").is_some(),
        "two events that day: both listed with a note to ask",
    );
    check(
        ok,
        "google-calendar",
        cal.connected() && cal.has_client(),
        "connected before disconnect",
    );
    cal.disconnect("ada@example.com").await;
    check(
        ok,
        "google-calendar",
        !cal.connected() && cal.accounts().is_empty() && cal.has_client(),
        "disconnect clears the sign-in, keeps the client",
    );
    let off = cal.run("calendar_find", &json!({ "last": true })).await;
    check(
        ok,
        "google-calendar",
        off.get("error")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("calendar_day")),
        "not connected says to use calendar_day",
    );
    check(
        ok,
        "google-calendar",
        day_link("2026-12-10", "Ada@Example.com").as_deref()
            == Some(
                "https://calendar.google.com/calendar/r/day/2026/12/10?authuser=ada%40example.com",
            ),
        "day link",
    );
    check(
        ok,
        "google-calendar",
        day_link("10 Dec", "a@b.com").is_none(),
        "bad day refused",
    );
}

pub(super) fn seed_calendar_mock(initial: &mut MockState) {
    initial
        .token_owners
        .insert("tok:refresh".to_owned(), "ada@example.com".to_owned());
    let mut evs = BTreeMap::new();
    evs.insert(
        "gym".to_owned(),
        json!({
            "id": "gym", "summary": "Prepare for a meeting",
            "start": { "dateTime": "2026-12-10T08:30:00Z", "timeZone": "Europe/London" },
            "end": { "dateTime": "2026-12-10T09:00:00Z", "timeZone": "Europe/London" },
            "attendees": [{ "email": "ada@example.com", "self": true }]
        }),
    );
    evs.insert(
        "sam".to_owned(),
        json!({
            "id": "sam", "summary": "Coffee with Sam",
            "start": { "dateTime": "2026-12-07T15:00:00Z" },
            "end": { "dateTime": "2026-12-07T15:30:00Z" },
            "attendees": [
                { "email": "ada@example.com", "self": true },
                { "email": "sam@example.net", "displayName": "Sam", "responseStatus": "tentative", "organizer": true }
            ],
            "organizer": { "email": "sam@example.net", "displayName": "Sam" },
            "location": "Monmouth, Borough",
            "hangoutLink": "https://meet.google.com/abc-defg-hij",
            "description": "<p>Agenda:</p><ul><li>Q1 plan &amp; budget</li></ul>"
        }),
    );
    evs.insert(
        "sync".to_owned(),
        json!({
            "id": "sync", "summary": "Weekly sync",
            "start": { "dateTime": "2026-12-07T15:00:00Z" },
            "end": { "dateTime": "2026-12-07T15:45:00Z" }
        }),
    );
    initial.events.insert("ada@example.com".to_owned(), evs);
}
