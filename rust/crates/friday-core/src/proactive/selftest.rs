use std::fs;
use std::path::Path;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use chrono::{Local, NaiveDate, TimeZone};
use serde_json::{Value, json};

use crate::chronicle::{StructuredFuture, StructuredModel};
use crate::home::FridayHome;

use super::ProactiveService;
use super::time::{format_local, new_uuid_v4};

struct StubProactiveModel;

impl StructuredModel for StubProactiveModel {
    fn structured<'a>(
        &'a self,
        _model: &'a str,
        _instruction: &'a str,
        prompt: &'a str,
        _timeout: Duration,
    ) -> StructuredFuture<'a> {
        let reply = if prompt.starts_with("Request: ") {
            "Stub prompt answer"
        } else {
            "Stub brief"
        };
        Box::pin(async move { Ok(json!({ "message": reply })) })
    }
}

fn local_date(day: u32, hour: u32) -> f64 {
    let Some(naive) = NaiveDate::from_ymd_opt(2025, 1, day).and_then(|d| d.and_hms_opt(hour, 0, 0))
    else {
        return 0.0;
    };
    let Some(dt) = Local
        .from_local_datetime(&naive)
        .earliest()
        .or_else(|| Local.from_local_datetime(&naive).latest())
    else {
        return 0.0;
    };
    #[expect(
        clippy::cast_precision_loss,
        reason = "Unix epoch seconds fit accurately in f64"
    )]
    {
        dt.timestamp() as f64
    }
}

async fn check_at(
    svc: &ProactiveService,
    sink: &Arc<Mutex<Vec<String>>>,
    label: &str,
    at: f64,
    expected: &[&str],
) -> bool {
    let start = sink.lock().unwrap_or_else(PoisonError::into_inner).len();
    svc.check(at).await;
    let seen: Vec<String> = sink
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .get(start..)
        .unwrap_or_default()
        .to_vec();
    println!("reminders: {label}: {seen:?}");
    seen.iter().map(String::as_str).eq(expected.iter().copied())
}

fn schedule(svc: &ProactiveService, text: &str, at: f64, mut extra: Value) -> bool {
    if let Some(obj) = extra.as_object_mut() {
        obj.insert("text".to_owned(), Value::String(text.to_owned()));
        obj.insert(
            "when".to_owned(),
            Value::String(format_local(at, "%Y-%m-%d %H:%M")),
        );
    }
    svc.run_tool("set_reminder", &extra, local_date(6, 8))
        .and_then(|v| v.get("id").and_then(Value::as_str).map(str::to_owned))
        .is_some()
}

fn open_service(
    home: &FridayHome,
    file: &Path,
    sink: &Arc<Mutex<Vec<String>>>,
) -> ProactiveService {
    let svc = ProactiveService::open_file(home.clone(), file.to_path_buf());
    let sink = Arc::clone(sink);
    svc.set_handlers(
        Arc::new(move |text| {
            sink.lock()
                .unwrap_or_else(PoisonError::into_inner)
                .push(text.to_owned());
        }),
        Some(Arc::new(StubProactiveModel)),
        None,
    );
    svc
}

async fn verify_reminders(home: &FridayHome, file: &Path, msgs: &Arc<Mutex<Vec<String>>>) -> bool {
    let mut svc = open_service(home, file, msgs);
    if !(schedule(&svc, "One time", local_date(6, 9), json!({}))
        && check_at(
            &svc,
            msgs,
            "overdue one-shot",
            local_date(6, 10),
            &["Reminder: One time"],
        )
        .await
        && check_at(&svc, msgs, "one-shot second check", local_date(6, 10), &[]).await)
    {
        return false;
    }
    svc = open_service(home, file, msgs);
    if !(check_at(&svc, msgs, "one-shot after reload", local_date(6, 10), &[]).await
        && schedule(
            &svc,
            "Daily",
            local_date(6, 9),
            json!({ "repeat": "daily" }),
        )
        && check_at(
            &svc,
            msgs,
            "daily first delivery",
            local_date(6, 10),
            &["Reminder: Daily"],
        )
        .await
        && svc
            .reminders()
            .first()
            .is_some_and(|r| (r.at - local_date(7, 9)).abs() < 1.0)
        && check_at(
            &svc,
            msgs,
            "daily next day",
            local_date(7, 9),
            &["Reminder: Daily"],
        )
        .await
        && check_at(&svc, msgs, "daily second check", local_date(7, 9), &[]).await
        && svc
            .reminders()
            .first()
            .is_some_and(|r| (r.at - local_date(8, 9)).abs() < 1.0))
    {
        return false;
    }
    let Some(daily) = svc.reminders().into_iter().next() else {
        return false;
    };
    svc.cancel(&daily.id)
        && schedule(
            &svc,
            "Summarize progress",
            local_date(7, 9),
            json!({ "prompt": true }),
        )
        && check_at(
            &svc,
            msgs,
            "scheduled prompt",
            local_date(7, 10),
            &["Stub prompt answer"],
        )
        .await
}

pub async fn selftest(home: &FridayHome) -> bool {
    let file = home.join(format!("proactive-selftest-{}.json", new_uuid_v4()));
    let _cleanup = scopeguard::guard(file.clone(), |p| {
        let _removed = fs::remove_file(p);
    });
    let msgs: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));
    if !verify_reminders(home, &file, &msgs).await {
        return false;
    }

    let mut svc = open_service(home, &file, &msgs);
    let _enabled = svc.set_morning_brief(true);
    if !(check_at(
        &svc,
        &msgs,
        "morning at 09:00",
        local_date(8, 9),
        &["Stub brief"],
    )
    .await
        && check_at(&svc, &msgs, "morning second check", local_date(8, 9), &[]).await)
    {
        return false;
    }
    svc = open_service(home, &file, &msgs);
    if !(check_at(&svc, &msgs, "morning after reload", local_date(8, 9), &[]).await
        && check_at(&svc, &msgs, "fresh day at 13:00", local_date(9, 13), &[]).await)
    {
        return false;
    }

    let nudged: Vec<bool> = (1..=5)
        .map(|i| svc.nudge(&format!("Nudge {i}"), local_date(9, 13)))
        .collect();
    println!("reminders: nudge results: {nudged:?}");
    let history = svc
        .run_tool("nudge_history", &json!({}), local_date(9, 13))
        .and_then(|v| v.get("history").and_then(Value::as_array).cloned())
        .unwrap_or_default();
    let texts: Vec<String> = history
        .iter()
        .filter_map(|row| row.get("text").and_then(Value::as_str).map(str::to_owned))
        .collect();
    println!("reminders: history: {texts:?}");
    let past = svc.run_tool(
        "set_reminder",
        &json!({ "text": "Past", "when": "2025-01-06 07:00" }),
        local_date(6, 8),
    );
    let error = past
        .as_ref()
        .and_then(|v| v.get("error").and_then(Value::as_str));
    println!("reminders: past time: {}", error.unwrap_or("no error"));
    let expected_texts: Vec<String> = msgs
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .iter()
        .rev()
        .cloned()
        .collect();
    nudged == [true, true, true, true, false]
        && texts == expected_texts
        && history.len() == 9
        && error == Some("The reminder time must be in the future.")
}
