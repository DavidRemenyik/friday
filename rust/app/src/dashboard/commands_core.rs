use std::sync::Arc;

use friday_core::chronicle::{activity_summary, recent_activity};
use friday_core::proactive::{format_local, valid_time};
use friday_core::services::test_flight_url;
use serde_json::Value;
use tauri::State;

use super::DashboardState;
use super::types::{
    ActivityEntryDto, HomeSnapshot, PermissionItem, ProactiveHistoryDto, ReminderDto,
    RemindersSnapshot, RemindersUpdatePayload, SummaryEntryDto, TimelineSnapshot,
};

pub(crate) fn build_home_snapshot(dash: &DashboardState) -> HomeSnapshot {
    let readiness = dash.provider.readiness();
    let acc = dash.account.state();
    let cloud_enabled = dash
        .settings
        .raw_bool("cloudContextEnabled")
        .unwrap_or(false);
    let cloud_synced = dash.home.join("cloud-sync.json").exists();
    let cloud_status_text = if !acc.signed_in() || acc.waitlisted() {
        "Sign in to Friday Cloud to sync memory with your iPhone and agents.".to_owned()
    } else if !cloud_enabled {
        "Off. Turn on to sync an encrypted copy with your iPhone and agents.".to_owned()
    } else if cloud_synced {
        "Encrypted sync active.".to_owned()
    } else {
        "Enabled · waiting for first sync.".to_owned()
    };
    HomeSnapshot {
        provider_ready: readiness.is_ready,
        provider_title: readiness.status_title,
        provider_subtitle: readiness.status_subtitle,
        permissions: collect_permissions(),
        signed_in: acc.signed_in(),
        waitlisted: acc.waitlisted(),
        cloud_enabled,
        cloud_status_text,
        cloud_failure: None,
        cloud_synced,
        test_flight_url: test_flight_url(&dash.settings).map(Into::into),
    }
}

pub(crate) fn collect_permissions() -> Vec<PermissionItem> {
    vec![
        PermissionItem {
            id: "microphone".to_owned(),
            title: "Microphone".to_owned(),
            detail:
                "Lets Friday hear you when you hold the talk key, and listen for her wake word."
                    .to_owned(),
            state: "granted".to_owned(),
        },
        PermissionItem {
            id: "screen".to_owned(),
            title: "Screen".to_owned(),
            detail: "Lets Friday see the active screen while a voice conversation is open."
                .to_owned(),
            state: "granted".to_owned(),
        },
        PermissionItem {
            id: "accessibility".to_owned(),
            title: "Accessibility".to_owned(),
            detail: "Lets Friday read controls, switch tabs, and act on your desktop when asked."
                .to_owned(),
            state: "granted".to_owned(),
        },
    ]
}

pub(crate) fn build_timeline_snapshot(dash: &DashboardState) -> TimelineSnapshot {
    if dash.activity_store.is_none() {
        return TimelineSnapshot {
            summaries: Vec::new(),
            activities: Vec::new(),
        };
    }
    let summary_val = activity_summary(&dash.home, "this week");
    let summaries = summary_val
        .get("summaries")
        .and_then(Value::as_array)
        .map(|rows| {
            rows.iter()
                .rev()
                .filter_map(|row| {
                    let text = row.get("summary_text").and_then(Value::as_str)?;
                    if text.is_empty() {
                        return None;
                    }
                    let key = row.get("period_key").and_then(Value::as_f64)?;
                    let level = row.get("level").and_then(Value::as_str).unwrap_or("day");
                    Some(SummaryEntryDto {
                        id: format!("{level}-{key}"),
                        level: level.to_owned(),
                        timestamp: key,
                        text: text.to_owned(),
                    })
                })
                .collect()
        })
        .unwrap_or_default();

    let recent_val = recent_activity(&dash.home, 240);
    let activities = recent_val
        .get("activity")
        .and_then(Value::as_array)
        .map(|rows| {
            rows.iter()
                .rev()
                .filter_map(|row| {
                    let id = row.get("id").and_then(Value::as_i64)?;
                    let app = row.get("app").and_then(Value::as_str)?.to_owned();
                    let timestamp = row
                        .get("last_seen_at")
                        .and_then(Value::as_f64)
                        .or_else(|| row.get("captured_at").and_then(Value::as_f64))
                        .unwrap_or(0.0);
                    let title = row
                        .get("title")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .trim()
                        .to_owned();
                    let content = row.get("content").and_then(Value::as_str).unwrap_or("");
                    let preview = content
                        .lines()
                        .map(str::trim)
                        .find(|line| !line.is_empty())
                        .unwrap_or("")
                        .to_owned();
                    Some(ActivityEntryDto {
                        id,
                        timestamp,
                        app,
                        title,
                        preview,
                    })
                })
                .collect()
        })
        .unwrap_or_default();

    TimelineSnapshot {
        summaries,
        activities,
    }
}

pub(crate) fn build_reminders_snapshot(dash: &DashboardState) -> RemindersSnapshot {
    let reminders = dash
        .proactive
        .reminders()
        .into_iter()
        .map(|r| ReminderDto {
            id: r.id,
            text: r.text,
            at: r.at,
            repeat: r.repeat,
            every_minutes: r.every_minutes,
            prompt: r.prompt,
        })
        .collect();
    let settings = dash.proactive.settings();
    let history = dash
        .proactive
        .history()
        .into_iter()
        .rev()
        .take(15)
        .enumerate()
        .map(|(idx, msg)| {
            let at = format_local(msg.at, "%b %-d, %H:%M");
            ProactiveHistoryDto {
                id: format!("{idx}-{at}-{}", msg.kind),
                at,
                kind: msg.kind,
                text: msg.text,
            }
        })
        .collect();
    RemindersSnapshot {
        reminders,
        morning_brief: settings.morning_brief,
        morning_time: settings.morning_time,
        evening_wrap: settings.evening_wrap,
        evening_time: settings.evening_time,
        nudges: settings.nudges,
        history,
    }
}

#[tauri::command]
pub(crate) fn dashboard_home(dash: State<'_, Arc<DashboardState>>) -> HomeSnapshot {
    build_home_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_timeline_get(dash: State<'_, Arc<DashboardState>>) -> TimelineSnapshot {
    build_timeline_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_reminders_get(dash: State<'_, Arc<DashboardState>>) -> RemindersSnapshot {
    build_reminders_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_reminders_cancel(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
) -> RemindersSnapshot {
    let _cancelled = dash.proactive.cancel(&id);
    build_reminders_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_reminders_update(
    dash: State<'_, Arc<DashboardState>>,
    payload: RemindersUpdatePayload,
) -> RemindersSnapshot {
    let mut s = dash.proactive.settings();
    if let Some(v) = payload.morning_brief {
        s.morning_brief = v;
    }
    if let Some(ref t) = payload.morning_time {
        let trimmed = t.trim();
        if valid_time(trimmed) {
            trimmed.clone_into(&mut s.morning_time);
        }
    }
    if let Some(v) = payload.evening_wrap {
        s.evening_wrap = v;
    }
    if let Some(ref t) = payload.evening_time {
        let trimmed = t.trim();
        if valid_time(trimmed) {
            trimmed.clone_into(&mut s.evening_time);
        }
    }
    if let Some(v) = payload.nudges {
        s.nudges = v;
    }
    let _saved = dash.proactive.update_settings(s);
    build_reminders_snapshot(&dash)
}
