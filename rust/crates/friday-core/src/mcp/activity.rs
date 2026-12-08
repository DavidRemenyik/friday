use std::time::{SystemTime, UNIX_EPOCH};

use chrono::{Datelike, Duration, Local, NaiveDate, TimeZone};
use rusqlite::types::ValueRef;
use rusqlite::{Connection, OpenFlags, params_from_iter};
use serde_json::{Map, Value, json};

use crate::home::FridayHome;

fn open_readonly(home: &FridayHome) -> Option<Connection> {
    let path = home.join("activity.sqlite");
    if !path.is_file() {
        return None;
    }
    Connection::open_with_flags(
        path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .ok()
}

fn now_epoch() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}

fn query_rows<P>(conn: &Connection, sql: &str, params: P) -> Vec<Value>
where
    P: IntoIterator,
    P::Item: rusqlite::ToSql,
{
    let Ok(mut stmt) = conn.prepare(sql) else {
        return Vec::new();
    };
    let col_names: Vec<String> = stmt.column_names().map(str::to_owned).collect();
    let Ok(mut rows) = stmt.query(params_from_iter(params)) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    while let Ok(Some(row)) = rows.next() {
        let mut obj = Map::new();
        for (idx, name) in col_names.iter().enumerate() {
            let Ok(cell) = row.get_ref(idx) else {
                continue;
            };
            let val = match cell {
                ValueRef::Integer(n) => Value::from(n),
                ValueRef::Real(f) => Value::from(f),
                ValueRef::Text(bytes) => Value::String(String::from_utf8_lossy(bytes).into_owned()),
                ValueRef::Null | ValueRef::Blob(_) => continue,
            };
            obj.insert(name.clone(), val);
        }
        out.push(Value::Object(obj));
    }
    out
}

pub fn search_activity(home: &FridayHome, query: &str, days: i64) -> Value {
    let tokens: Vec<String> = query
        .split(|c: char| !c.is_alphanumeric())
        .filter(|tok| !tok.is_empty())
        .take(16)
        .map(|tok| {
            let clipped: String = tok.chars().take(60).collect();
            format!("\"{clipped}\"")
        })
        .collect();
    if tokens.is_empty() {
        return json!({ "error": "Enter a word or phrase to search." });
    }
    let Some(conn) = open_readonly(home) else {
        return json!({ "snapshots": [], "summaries": [] });
    };
    let fts_match = tokens.join(" AND ");
    let span = days.clamp(1, 3650);
    #[expect(
        clippy::cast_precision_loss,
        reason = "day span in seconds fits accurately in f64"
    )]
    let after = now_epoch() - (span as f64) * 86_400.0;
    let snaps_sql = "\
        SELECT s.snapshot_id AS id,s.app,s.window_title AS title,s.url,s.last_seen_at AS time,\
            snippet(snapshots_fts,-1,'','',' \u{2026} ',27) AS excerpt \
        FROM snapshots_fts JOIN snapshots s ON s.snapshot_id=snapshots_fts.rowid \
        WHERE snapshots_fts MATCH ?1 AND s.last_seen_at>=?2 ORDER BY rank,s.last_seen_at DESC LIMIT 15";
    let sum_sql = "\
        SELECT c.level,c.period_key AS time,snippet(chronicle_fts,0,'','',' \u{2026} ',32) AS excerpt \
        FROM chronicle_fts JOIN chronicle c ON c.rowid=chronicle_fts.rowid \
        WHERE chronicle_fts MATCH ?1 AND c.level='day' AND c.period_key>=?2 AND c.is_dirty=0 ORDER BY rank LIMIT 8";
    let params: [rusqlite::types::Value; 2] = [fts_match.into(), after.into()];
    let hits = query_rows(&conn, snaps_sql, params.clone());
    let summaries = query_rows(&conn, sum_sql, params);
    json!({ "snapshots": hits, "summaries": summaries })
}

pub fn recent_activity(home: &FridayHome, minutes: i64) -> Value {
    let Some(conn) = open_readonly(home) else {
        return json!({ "activity": [] });
    };
    let span = minutes.clamp(1, 720);
    #[expect(
        clippy::cast_precision_loss,
        reason = "minute span in seconds fits accurately in f64"
    )]
    let after = now_epoch() - (span as f64) * 60.0;
    let sql = "\
        SELECT snapshot_id AS id,app,window_title AS title,url,focused_name AS focus,\
            captured_at,last_seen_at,substr(content,1,1500) AS content \
        FROM snapshots WHERE last_seen_at>=?1 ORDER BY last_seen_at DESC LIMIT 20";
    let mut rows = query_rows(&conn, sql, [after]);
    rows.reverse();
    json!({ "activity": rows })
}

pub fn read_snapshots(home: &FridayHome, raw_ids: &str) -> Value {
    let ids: Vec<i64> = raw_ids
        .split(|c: char| !c.is_ascii_digit())
        .filter(|part| !part.is_empty())
        .filter_map(|part| part.parse::<i64>().ok())
        .take(8)
        .collect();
    if ids.is_empty() {
        return json!({ "error": "Pass snapshot ids from a search, for example 12,15." });
    }
    let Some(conn) = open_readonly(home) else {
        return json!({ "snapshots": [] });
    };
    let placeholders = vec!["?"; ids.len()].join(",");
    let sql = format!(
        "SELECT snapshot_id AS id,app,window_title AS title,url,focused_role,focused_name,\
         captured_at,last_seen_at,content FROM snapshots WHERE snapshot_id IN ({placeholders})"
    );
    let rows = query_rows(&conn, &sql, ids);
    json!({ "snapshots": rows })
}

pub fn activity_summary(home: &FridayHome, period: &str) -> Value {
    let name = period.trim();
    let Some((start, end)) = period_range(name) else {
        return json!({
            "error": "Use today, yesterday, this week, last week, this month, last month, or YYYY-MM-DD."
        });
    };
    let Some(conn) = open_readonly(home) else {
        return json!({ "period": name, "summaries": [] });
    };
    let sql = "\
        SELECT level,period_key,summary_text FROM chronicle \
        WHERE level='day' AND period_key>=?1 AND period_key<?2 ORDER BY period_key";
    let rows = query_rows(&conn, sql, [start, end]);
    json!({ "period": name, "summaries": rows })
}

fn day_start_epoch(date: NaiveDate) -> Option<f64> {
    let midnight = date.and_hms_opt(0, 0, 0)?;
    let local = Local
        .from_local_datetime(&midnight)
        .earliest()
        .or_else(|| Local.from_local_datetime(&midnight).latest())?;
    #[expect(
        clippy::cast_precision_loss,
        reason = "Unix epoch timestamps fit accurately in f64"
    )]
    Some(local.timestamp() as f64)
}

fn next_month(date: NaiveDate) -> Option<NaiveDate> {
    if date.month() == 12 {
        NaiveDate::from_ymd_opt(date.year().checked_add(1)?, 1, 1)
    } else {
        NaiveDate::from_ymd_opt(date.year(), date.month().checked_add(1)?, 1)
    }
}

fn prev_month(date: NaiveDate) -> Option<NaiveDate> {
    if date.month() == 1 {
        NaiveDate::from_ymd_opt(date.year().checked_sub(1)?, 12, 1)
    } else {
        NaiveDate::from_ymd_opt(date.year(), date.month().checked_sub(1)?, 1)
    }
}

fn period_range(name: &str) -> Option<(f64, f64)> {
    let today = Local::now().date_naive();
    let lower = name.to_lowercase();
    let (start_day, end_day) = match lower.as_str() {
        "today" => (today, today + Duration::days(1)),
        "yesterday" => (today - Duration::days(1), today),
        "this week" => {
            let offset = i64::from(today.weekday().num_days_from_monday());
            let monday = today - Duration::days(offset);
            (monday, monday + Duration::days(7))
        }
        "last week" => {
            let offset = i64::from(today.weekday().num_days_from_monday());
            let monday = today - Duration::days(offset) - Duration::days(7);
            (monday, monday + Duration::days(7))
        }
        "this month" => {
            let first = NaiveDate::from_ymd_opt(today.year(), today.month(), 1)?;
            (first, next_month(first)?)
        }
        "last month" => {
            let first = NaiveDate::from_ymd_opt(today.year(), today.month(), 1)?;
            (prev_month(first)?, first)
        }
        _ => {
            let parsed = NaiveDate::parse_from_str(name, "%Y-%m-%d").ok()?;
            if parsed.format("%Y-%m-%d").to_string() != name {
                return None;
            }
            (parsed, parsed + Duration::days(1))
        }
    };
    Some((day_start_epoch(start_day)?, day_start_epoch(end_day)?))
}
