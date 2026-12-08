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
use super::browser::LastOpened;
use super::selftest::check;
use super::selftest_calendar_extra::{seed_calendar_mock, verify_guests_delete_and_disconnect};
use super::selftest_http::ManualClock;
use super::selftest_mock::{CalendarMockServer, MockState};
use super::types::{ACCOUNTS_KEY, CLIENT_ID_KEY, DOMAINS_KEY, REFRESH_KEY, scoped};

pub async fn google_calendar_selftest(home: &FridayHome) -> bool {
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
    seed_calendar_mock(&mut initial);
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
        london,
    );

    if let Ok(gym_ts) = "2026-12-10T08:30:00Z".parse::<Timestamp>() {
        cal.set_last_opened(Some(LastOpened {
            title: "Prepare for a meeting".to_owned(),
            start: gym_ts,
            account: "ada@example.com".to_owned(),
        }));
    }
    let last = cal.run("calendar_find", &json!({ "last": true })).await;
    check(
        &mut ok,
        "google-calendar",
        last.pointer("/events/0/id").and_then(Value::as_str) == Some("gym"),
        "\"change it\" finds the event the form made",
    );
    let renamed = cal
        .run("calendar_change", &json!({ "id": "gym", "title": "Gym" }))
        .await;
    let (gym_title, last_call) = {
        let g = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        (
            g.events
                .get("ada@example.com")
                .and_then(|m| m.get("gym"))
                .and_then(|e| e.get("summary"))
                .and_then(Value::as_str)
                .map(str::to_owned),
            g.calls.last().cloned(),
        )
    };
    check(
        &mut ok,
        "google-calendar",
        renamed.get("done").is_some() && gym_title.as_deref() == Some("Gym"),
        "a rename with no guests saves at once",
    );
    check(
        &mut ok,
        "google-calendar",
        last_call
            .as_ref()
            .is_some_and(|c| c.query.contains("sendUpdates=none")),
        "a rename sends no email",
    );
    check(
        &mut ok,
        "google-calendar",
        last_call
            .as_ref()
            .and_then(|c| c.body.as_ref())
            .and_then(|b| b.get("start"))
            .is_none(),
        "a rename leaves the time alone",
    );

    verify_move_gate(&mut ok, &cal, &server, &clock, &turns).await;
    verify_guests_delete_and_disconnect(&mut ok, &cal, &server, &clock, &turns).await;
    ok
}

async fn verify_move_gate(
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
    let mv = json!({ "id": "gym", "start": "2026-12-10T10:00" });
    let first = cal.run("calendar_change", &mv).await;
    check(
        ok,
        "google-calendar",
        first.get("ask").is_some() && first.get("done").is_none(),
        "a move asks first",
    );
    let too_soon = cal.run("calendar_change", &mv).await;
    check(
        ok,
        "google-calendar",
        too_soon.get("done").is_none(),
        "calling again without the user speaking still doesn't move it",
    );
    say();
    let moved = cal.run("calendar_change", &mv).await;
    let (s_str, e_str) = {
        let g = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        let ev = g.events.get("ada@example.com").and_then(|m| m.get("gym"));
        (
            ev.and_then(|e| e.pointer("/start/dateTime"))
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
            ev.and_then(|e| e.pointer("/end/dateTime"))
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
        )
    };
    check(
        ok,
        "google-calendar",
        moved.get("done").is_some()
            && s_str.starts_with("2026-12-10T10:00:00")
            && e_str.starts_with("2026-12-10T10:30:00"),
        "after a yes it moves to 10:00 and keeps 30 minutes",
    );
    let other = cal
        .run(
            "calendar_change",
            &json!({ "id": "gym", "start": "2026-12-10T11:00" }),
        )
        .await;
    check(
        ok,
        "google-calendar",
        other.get("ask").is_some(),
        "a different move asks again",
    );
}
