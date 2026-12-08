use std::time::{SystemTime, UNIX_EPOCH};

use chrono::{DateTime, Duration, Local, NaiveDateTime, TimeZone};
use uuid::Builder;

use super::Reminder;

pub fn new_uuid_v4() -> String {
    let mut bytes = [0u8; 16];
    let _filled = getrandom::fill(&mut bytes);
    Builder::from_random_bytes(bytes).into_uuid().to_string()
}

pub fn valid_time(text: &str) -> bool {
    let bytes = text.as_bytes();
    if bytes.len() != 5 || bytes.get(2) != Some(&b':') {
        return false;
    }
    let Some((hh, mm)) = text.split_once(':') else {
        return false;
    };
    matches!(
        (hh.parse::<u8>(), mm.parse::<u8>()),
        (Ok(h), Ok(m)) if h <= 23 && m <= 59
    )
}

pub fn format_local(ts: f64, fmt: &str) -> String {
    local_datetime(ts).map_or_else(String::new, |dt| dt.format(fmt).to_string())
}

pub fn parse_local_datetime(text: &str) -> Option<f64> {
    let naive = NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M").ok()?;
    if naive.format("%Y-%m-%d %H:%M").to_string() != text {
        return None;
    }
    let dt = Local
        .from_local_datetime(&naive)
        .earliest()
        .or_else(|| Local.from_local_datetime(&naive).latest())?;
    Some(i64_to_f64(dt.timestamp()))
}

pub fn local_datetime(ts: f64) -> Option<DateTime<Local>> {
    #[expect(
        clippy::cast_possible_truncation,
        reason = "Unix epoch seconds fit in i64"
    )]
    DateTime::from_timestamp(ts.trunc() as i64, 0).map(|dt| dt.with_timezone(&Local))
}

pub fn same_local_day(a: f64, b: f64) -> bool {
    match (local_datetime(a), local_datetime(b)) {
        (Some(da), Some(db)) => da.date_naive() == db.date_naive(),
        _ => false,
    }
}

pub fn yesterday_string(now: f64) -> Option<String> {
    let dt = local_datetime(now)?;
    let yesterday = dt.date_naive() - Duration::days(1);
    Some(yesterday.format("%Y-%m-%d").to_string())
}

pub fn next_date(reminder: &Reminder, after: f64) -> Option<f64> {
    if let Some(minutes) = reminder.every_minutes
        && minutes > 0
    {
        let seconds = i64_to_f64(minutes) * 60.0;
        let elapsed = (after - reminder.at).max(0.0);
        return Some(reminder.at + ((elapsed / seconds).floor() + 1.0) * seconds);
    }
    let step = match reminder.repeat.as_str() {
        "daily" => 1i64,
        "weekly" => 7i64,
        _ => return None,
    };
    let rem_dt = local_datetime(reminder.at)?;
    let now_dt = local_datetime(after)?;
    let days = (now_dt.date_naive() - rem_dt.date_naive()).num_days();
    let offset = (days / step * step).max(step);
    let candidate_naive = (rem_dt.date_naive() + Duration::days(offset)).and_time(rem_dt.time());
    let candidate = Local
        .from_local_datetime(&candidate_naive)
        .earliest()
        .or_else(|| Local.from_local_datetime(&candidate_naive).latest())?;
    let candidate_ts = i64_to_f64(candidate.timestamp());
    if candidate_ts > after {
        return Some(candidate_ts);
    }
    let next_naive = (rem_dt.date_naive() + Duration::days(offset + step)).and_time(rem_dt.time());
    let next = Local
        .from_local_datetime(&next_naive)
        .earliest()
        .or_else(|| Local.from_local_datetime(&next_naive).latest())?;
    Some(i64_to_f64(next.timestamp()))
}

#[expect(
    clippy::cast_precision_loss,
    reason = "Unix epoch seconds fit accurately in f64"
)]
const fn i64_to_f64(v: i64) -> f64 {
    v as f64
}

pub fn now_epoch() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}
