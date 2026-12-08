use std::sync::{Arc, PoisonError};
use std::time::Duration;

use jiff::Timestamp;
use jiff::tz::TimeZone;
use serde_json::{Value, json};

use crate::account::auth::build_ordinary_http_client;
use crate::connections::turns::{UnavailableBrowserOpener, UserTurns};
use crate::home::FridayHome;
use crate::secrets::Secrets;

use super::GoogleCalendar;
use super::event::build;
use super::selftest::check;
use super::selftest_http::ManualClock;
use super::selftest_mock::{CalendarMockServer, MockState};
use super::types::{ACCOUNTS_KEY, CLIENT_ID_KEY, DOMAINS_KEY, REFRESH_KEY, scoped};

pub async fn calendar_book_selftest(home: &FridayHome) -> bool {
    let mut ok = true;
    let Ok(london) = TimeZone::get("Europe/London") else {
        return false;
    };
    let Ok(start_ts) = "2026-12-02T12:00:00Z".parse::<Timestamp>() else {
        return false;
    };
    let clock = Arc::new(ManualClock::new(UserTurns::from_epoch_secs(
        start_ts.as_second(),
    )));
    let turns = Arc::new(UserTurns::new());
    let secrets = Arc::new(Secrets::for_home(home, true));
    secrets.write(&scoped(CLIENT_ID_KEY, "example.com"), "client");
    secrets.write(DOMAINS_KEY, "example.com");
    secrets.write(&scoped(REFRESH_KEY, "ada@example.com"), "refresh");
    secrets.write(ACCOUNTS_KEY, "ada@example.com");
    let mut initial = MockState::default();
    initial
        .token_owners
        .insert("tok:refresh".to_owned(), "ada@example.com".to_owned());
    let Some(server) = CalendarMockServer::start(initial).await else {
        return false;
    };
    let Ok(http) = build_ordinary_http_client() else {
        return false;
    };
    let cal = GoogleCalendar::with_config(
        secrets,
        Arc::clone(&turns),
        clock.clone(),
        Arc::new(UnavailableBrowserOpener),
        http,
        server.endpoints.clone(),
        london.clone(),
    );
    verify_first_booking(&mut ok, &cal, &server, &clock, &turns).await;
    let lunch = json!({ "title": "Lunch with Max", "start": "2026-12-03T13:00", "account": "ada@example.com" });
    verify_corrections_and_guests(&mut ok, &cal, &server, &clock, &turns, &london, &lunch).await;
    ok
}

fn advance_turn(clock: &ManualClock, turns: &UserTurns) {
    turns.heard_at(clock.advance(Duration::from_secs(1)));
    clock.advance(Duration::from_secs(1));
}

fn post_count(server: &CalendarMockServer) -> usize {
    server
        .state
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .calls
        .iter()
        .filter(|c| c.method == "POST")
        .count()
}

async fn verify_first_booking(
    ok: &mut bool,
    cal: &GoogleCalendar,
    server: &CalendarMockServer,
    clock: &ManualClock,
    turns: &UserTurns,
) {
    let gym = json!({ "title": "Gym", "start": "2026-12-10T08:30", "account": "ada@example.com" });
    let first = cal.book(&gym).await;
    check(
        ok,
        "calendar-book",
        first.get("ask").and_then(Value::as_str)
            == Some("Gym, Thursday 10 December, 8:30 to 9:00. Save it?"),
        "read-back",
    );
    check(
        ok,
        "calendar-book",
        post_count(server) == 0,
        "nothing saved on the first call",
    );
    let too_soon = cal.book(&gym).await;
    check(
        ok,
        "calendar-book",
        too_soon.get("done").is_none() && post_count(server) == 0,
        "no save without the user speaking",
    );
    advance_turn(clock, turns);
    let saved = cal.book(&gym).await;
    check(
        ok,
        "calendar-book",
        saved.get("done").is_some() && post_count(server) == 1,
        "saved after a yes",
    );
    let first_post = server
        .state
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .calls
        .iter()
        .find(|c| c.method == "POST")
        .cloned();
    let body = first_post.as_ref().and_then(|c| c.body.as_ref());
    check(
        ok,
        "calendar-book",
        body.and_then(|b| b.get("summary")).and_then(Value::as_str) == Some("Gym")
            && body.and_then(|b| b.get("description")).is_none()
            && body.and_then(|b| b.get("attendees")).is_none(),
        "title Gym, no description, no guests",
    );
    check(
        ok,
        "calendar-book",
        body.and_then(|b| b.pointer("/start/dateTime"))
            .and_then(Value::as_str)
            == Some("2026-12-10T08:30:00Z")
            && body
                .and_then(|b| b.pointer("/end/dateTime"))
                .and_then(Value::as_str)
                == Some("2026-12-10T09:00:00Z"),
        "8:30 to 9:00 London",
    );
    check(
        ok,
        "calendar-book",
        first_post
            .as_ref()
            .is_some_and(|c| c.query.contains("sendUpdates=none")),
        "no email",
    );
    check(
        ok,
        "calendar-book",
        cal.last_event().as_ref().map(|e| e.id.as_str()) == Some("new1"),
        "remembered for \"change it\"",
    );
}

async fn verify_corrections_and_guests(
    ok: &mut bool,
    cal: &GoogleCalendar,
    server: &CalendarMockServer,
    clock: &ManualClock,
    turns: &UserTurns,
    london: &TimeZone,
    lunch: &Value,
) {
    let _first = cal.book(lunch).await;
    let later = json!({ "title": "Lunch with Max", "start": "2026-12-03T13:30", "account": "ada@example.com" });
    advance_turn(clock, turns);
    let corrected = cal.book(&later).await;
    check(
        ok,
        "calendar-book",
        corrected
            .get("ask")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("13:30"))
            && post_count(server) == 1,
        "a correction reads back the new time",
    );
    advance_turn(clock, turns);
    let _saved_later = cal.book(&later).await;
    check(
        ok,
        "calendar-book",
        post_count(server) == 2,
        "saved at 13:30 after a yes",
    );

    let coffee = json!({ "title": "Coffee with Sam", "start": "2026-12-07T15:00", "account": "ada@example.com", "guests": "sam@example.net" });
    let ask = cal.book(&coffee).await;
    check(
        ok,
        "calendar-book",
        ask.get("ask").and_then(Value::as_str).is_some_and(|s| {
            s.contains("with sam@example.net") && s.contains("send them an email")
        }),
        "asks about the invitation",
    );
    advance_turn(clock, turns);
    let no_ans = cal.book(&coffee).await;
    check(
        ok,
        "calendar-book",
        no_ans.get("done").is_none() && post_count(server) == 2,
        "with a guest it needs notify",
    );
    let quiet = cal
        .book(&json!({ "title": "Coffee with Sam", "start": "2026-12-07T15:00", "account": "ada@example.com", "guests": "sam@example.net", "notify": false }))
        .await;
    check(
        ok,
        "calendar-book",
        quiet.get("done").is_some() && post_count(server) == 3,
        "a no saves with Sam on it and no email",
    );

    let dentist = json!({ "title": "Dentist", "start": "2026-12-14T10:00", "account": "ada@example.com", "location": "Harley Street" });
    let _ask_d = cal.book(&dentist).await;
    advance_turn(clock, turns);
    let _save_d = cal.book(&dentist).await;
    let ny = build(
        &json!({ "title": "Call", "start": "2026-12-07T10:00", "account": "a@b.com", "time_zone": "America/New_York" }),
        cal.now_ts(),
        london,
    );
    check(
        ok,
        "calendar-book",
        ny.get("say").and_then(Value::as_str)
            == Some("Call, Monday 7 December, 10:00 to 10:30 America/New_York time."),
        "zone said when not local",
    );
    let past = cal
        .book(&json!({ "title": "Old", "start": "2026-12-01T10:00", "account": "ada@example.com" }))
        .await;
    check(
        ok,
        "calendar-book",
        past.get("error").is_some(),
        "past start still refused",
    );
}
