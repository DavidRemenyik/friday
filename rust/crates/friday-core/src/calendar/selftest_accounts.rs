use std::sync::{Arc, PoisonError};
use std::time::Duration;

use jiff::Timestamp;
use jiff::tz::TimeZone;
use serde_json::{Value, json};

use crate::account::auth::build_ordinary_http_client;
use crate::connections::turns::UserTurns;
use crate::home::FridayHome;
use crate::secrets::Secrets;

use super::GoogleCalendar;
use super::selftest::check;
use super::selftest_accounts_extra::verify_disconnect_oauth_and_cli;
use super::selftest_http::{LoopbackOAuthBrowser, ManualClock};
use super::selftest_mock::{CalendarMockServer, MockState};
use super::types::{ACCOUNTS_KEY, CLIENT_ID_KEY, DOMAINS_KEY, REFRESH_KEY, scoped};

pub async fn calendar_accounts_selftest(home: &FridayHome) -> bool {
    let mut ok = true;
    let Ok(london) = TimeZone::get("Europe/London") else {
        return false;
    };
    let Ok(start_ts) = "2026-12-02T12:00:00Z".parse::<Timestamp>() else {
        return false;
    };
    let (pp, mm) = ("ada@example.com", "ada@example.org");
    let clock = Arc::new(ManualClock::new(UserTurns::from_epoch_secs(
        start_ts.as_second(),
    )));
    let turns = Arc::new(UserTurns::new());
    let secrets = Arc::new(Secrets::for_home(home, true));
    secrets.write(&scoped(CLIENT_ID_KEY, "example.com"), "client-pp");
    secrets.write(&scoped(REFRESH_KEY, pp), "r-pp");
    secrets.write(&scoped(CLIENT_ID_KEY, "example.org"), "client-mm");
    secrets.write(DOMAINS_KEY, "example.org,example.com");
    secrets.write(&scoped(REFRESH_KEY, mm), "r-mm");
    secrets.write(ACCOUNTS_KEY, &format!("{mm},{pp}"));

    let mut initial = MockState {
        oauth_email: "oauth@example.org".to_owned(),
        ..MockState::default()
    };
    seed_two_accounts(&mut initial, pp, mm);
    let Some(server) = CalendarMockServer::start(initial).await else {
        return false;
    };
    let Ok(http) = build_ordinary_http_client() else {
        return false;
    };
    let browser = Arc::new(LoopbackOAuthBrowser::new());
    let mut cal = GoogleCalendar::with_config(
        Arc::clone(&secrets),
        Arc::clone(&turns),
        clock.clone(),
        browser,
        http,
        server.endpoints.clone(),
        london,
    );
    cal.set_oauth_timeout(Duration::from_secs(5));

    verify_multi_account_search(&mut ok, &cal, &server, pp, mm).await;
    let renamed = cal
        .run(
            "calendar_change",
            &json!({ "id": "pp1", "title": "Gym class" }),
        )
        .await;
    verify_multi_account_mutations(&mut ok, &cal, &clock, &turns, &renamed, pp, mm).await;
    verify_disconnect_oauth_and_cli(&mut ok, &cal, &server, &secrets, home, pp, mm).await;
    ok
}

fn seed_two_accounts(initial: &mut MockState, pp: &str, mm: &str) {
    initial
        .token_owners
        .insert("tok:r-pp".to_owned(), pp.to_owned());
    initial
        .token_owners
        .insert("tok:r-mm".to_owned(), mm.to_owned());
    initial.events.entry(pp.to_owned()).or_default().insert(
        "pp1".to_owned(),
        json!({ "id": "pp1", "summary": "Gym", "start": { "dateTime": "2026-12-10T08:30:00Z" }, "end": { "dateTime": "2026-12-10T09:00:00Z" } }),
    );
    initial.events.entry(mm.to_owned()).or_default().insert(
        "mm1".to_owned(),
        json!({ "id": "mm1", "summary": "Team standup", "start": { "dateTime": "2026-12-10T08:00:00Z" }, "end": { "dateTime": "2026-12-10T08:15:00Z" } }),
    );
}

async fn verify_multi_account_search(
    ok: &mut bool,
    cal: &GoogleCalendar,
    server: &CalendarMockServer,
    pp: &str,
    mm: &str,
) {
    let both = cal
        .run("calendar_find", &json!({ "day": "2026-12-10" }))
        .await;
    check(
        ok,
        "calendar-accounts",
        cal.accounts() == vec![mm.to_owned(), pp.to_owned()],
        "both accounts connected",
    );
    let clients_ok = {
        let g = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        g.clients_used.get("r-pp").map(String::as_str) == Some("client-pp")
            && g.clients_used.get("r-mm").map(String::as_str) == Some("client-mm")
    };
    check(
        ok,
        "calendar-accounts",
        clients_ok,
        "each account uses its Workspace's client",
    );
    let ids: Vec<&str> = both
        .get("events")
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .filter_map(|e| e.get("id").and_then(Value::as_str))
                .collect()
        })
        .unwrap_or_default();
    check(
        ok,
        "calendar-accounts",
        ids == vec!["mm1", "pp1"] && both.get("note").is_some(),
        "found on both, labelled",
    );
    let second_only = cal
        .run(
            "calendar_find",
            &json!({ "day": "2026-12-10", "account": mm }),
        )
        .await;
    check(
        ok,
        "calendar-accounts",
        second_only.pointer("/events/0/id").and_then(Value::as_str) == Some("mm1"),
        "a named calendar searches only that one",
    );
    let unknown = cal
        .run(
            "calendar_find",
            &json!({ "day": "2026-12-10", "account": "ada@elsewhere.net" }),
        )
        .await;
    check(
        ok,
        "calendar-accounts",
        unknown
            .get("error")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("isn't connected")),
        "unknown account refused",
    );
}

async fn verify_multi_account_mutations(
    ok: &mut bool,
    cal: &GoogleCalendar,
    clock: &ManualClock,
    turns: &UserTurns,
    renamed: &Value,
    pp: &str,
    mm: &str,
) {
    let say = || {
        let t = clock.advance(Duration::from_secs(1));
        turns.heard_at(t);
        clock.advance(Duration::from_secs(1));
    };
    check(
        ok,
        "calendar-accounts",
        renamed
            .get("done")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("example.com calendar")),
        "read-back names the calendar",
    );
    let last = cal.run("calendar_find", &json!({ "last": true })).await;
    check(
        ok,
        "calendar-accounts",
        last.pointer("/events/0/account").and_then(Value::as_str) == Some(pp),
        "\"change it\" remembers the account",
    );
    let mv = json!({ "id": "mm1", "account": mm, "start": "2026-12-10T09:00" });
    let _ask_mv = cal.run("calendar_change", &mv).await;
    say();
    let moved = cal.run("calendar_change", &mv).await;
    check(
        ok,
        "calendar-accounts",
        moved.get("done").is_some(),
        "mm1 moved on example.org after a yes",
    );
    let booking = json!({ "title": "Board prep", "start": "2026-12-11T10:00", "account": mm });
    let ask_b = cal.book(&booking).await;
    check(
        ok,
        "calendar-accounts",
        ask_b
            .get("ask")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("on your example.org calendar")),
        "booking read-back names example.org",
    );
    say();
    let saved = cal.book(&booking).await;
    check(
        ok,
        "calendar-accounts",
        saved.get("done").is_some(),
        "saved on example.org only",
    );
}
