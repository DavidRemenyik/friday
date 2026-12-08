mod model;

use std::collections::BTreeSet;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use chrono::{DateTime, Duration as ChronoDuration, Local, NaiveDate, TimeZone};
use friday_setup::{config, prompts};
use rusqlite::params;
use serde_json::Value;

use crate::capture::ActivityStore;
use crate::log::Log;
use crate::mask::mask_secrets;

pub use crate::mcp::activity::{
    activity_summary, read_snapshots, recent_activity, search_activity,
};
pub use model::{StructuredFuture, StructuredModel, VertexStructuredModel};

pub const FIRST_WEEKDAY: u32 = 2;
const MAX_PENDING_DAYS: usize = 7;
const MAX_SNAPSHOTS_PER_DAY: f64 = 60.0;
const SNAPSHOT_CONTENT_LIMIT: usize = 320;
const SUMMARY_LIMIT: usize = 1_800;

#[derive(Debug, Default)]
pub struct Chronicle {
    busy: Arc<AtomicBool>,
}

impl Chronicle {
    pub fn new() -> Self {
        Self {
            busy: Arc::new(AtomicBool::new(false)),
        }
    }

    pub async fn tick(&self, store: &ActivityStore, model: &dyn StructuredModel) -> bool {
        self.run_tick(store, model, false).await
    }

    pub async fn tick_for_selftest(
        &self,
        store: &ActivityStore,
        model: &dyn StructuredModel,
    ) -> bool {
        self.run_tick(store, model, true).await
    }

    async fn run_tick(
        &self,
        store: &ActivityStore,
        model: &dyn StructuredModel,
        include_today: bool,
    ) -> bool {
        if self
            .busy
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return false;
        }
        let _clear = scopeguard::guard(Arc::clone(&self.busy), |flag| {
            flag.store(false, Ordering::Release);
        });
        match summarize_days(store, model, include_today, now_epoch()).await {
            Ok(()) => true,
            Err(err) => {
                if include_today {
                    println!("Chronicle selftest error: {err}");
                } else {
                    Log::write("Activity Chronicle did not finish; will retry");
                }
                false
            }
        }
    }
}

pub async fn summarize_days(
    store: &ActivityStore,
    model: &dyn StructuredModel,
    include_today: bool,
    now: f64,
) -> Result<(), String> {
    let start_of_today = local_day_start_for(now).ok_or_else(|| "invalid local date".to_owned())?;
    let cutoff = if include_today {
        now + 1.0
    } else {
        start_of_today
    };
    let rows = store.rows(
        "SELECT DISTINCT last_seen_at FROM snapshots WHERE last_seen_at<?1 ORDER BY last_seen_at",
        [cutoff],
    );
    let mut candidate_days: BTreeSet<i64> = BTreeSet::new();
    for row in rows {
        if let Some(ts) = row.get("last_seen_at").and_then(Value::as_f64)
            && let Some(day_start) = local_day_start_for(ts)
            && (include_today || day_start < start_of_today)
        {
            candidate_days.insert(trunc_i64(day_start));
        }
    }
    let finished: BTreeSet<i64> = store
        .rows(
            "SELECT period_key FROM chronicle WHERE level='day' AND is_dirty=0",
            std::iter::empty::<i64>(),
        )
        .into_iter()
        .filter_map(|row| row.get("period_key").and_then(Value::as_f64))
        .map(trunc_i64)
        .collect();
    let pending: Vec<i64> = candidate_days.difference(&finished).copied().collect();
    let skip = pending.len().saturating_sub(MAX_PENDING_DAYS);
    let mut first_failure: Option<String> = None;

    for day_key in pending.into_iter().skip(skip) {
        let day_start = i64_to_f64(day_key);
        let Some(day_end) = next_local_day_start(day_start) else {
            continue;
        };
        let snapshots = store.rows(
            "SELECT snapshot_id, app, window_title, url, content FROM snapshots \
             WHERE last_seen_at>=?1 AND last_seen_at<?2 ORDER BY last_seen_at LIMIT ?3",
            [day_start, day_end, MAX_SNAPSHOTS_PER_DAY],
        );
        if snapshots.is_empty() {
            continue;
        }
        let mut ids = Vec::with_capacity(snapshots.len());
        let mut compact = Vec::with_capacity(snapshots.len());
        for row in snapshots {
            if let Some(id) = row.get("snapshot_id").and_then(Value::as_i64) {
                ids.push(id.to_string());
            }
            if let Value::Object(mut map) = row {
                let text = map
                    .get("content")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .chars()
                    .take(SNAPSHOT_CONTENT_LIMIT)
                    .collect::<String>();
                map.insert("content".to_owned(), Value::String(text));
                compact.push(Value::Object(map));
            }
        }
        let partial = day_start >= start_of_today;
        if let Err(err) = summarize_one_day(store, model, day_start, &compact, &ids, partial).await
            && first_failure.is_none()
        {
            first_failure = Some(err);
        }
    }
    first_failure.map_or(Ok(()), Err)
}

async fn summarize_one_day(
    store: &ActivityStore,
    model: &dyn StructuredModel,
    key: f64,
    items: &[Value],
    ids: &[String],
    partial: bool,
) -> Result<(), String> {
    let prompt = serde_json::to_string(items).unwrap_or_else(|_| "[]".to_owned());
    let result = model
        .structured(
            config::MEMORY_MODEL,
            prompts::DAY_SUMMARY,
            &prompt,
            Duration::from_secs(120),
        )
        .await?;
    let raw = result
        .get("summary")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "Chronicle model response had no summary".to_owned())?;
    let cleaned: String = mask_secrets(&raw.replace('\0', ""))
        .chars()
        .take(SUMMARY_LIMIT)
        .collect();
    let saved = store.write(
        "INSERT INTO chronicle(level,period_key,summary_text,snapshot_ids,is_dirty) \
         VALUES('day',?1,?2,?3,?4) \
         ON CONFLICT(level,period_key) DO UPDATE SET summary_text=excluded.summary_text, \
         snapshot_ids=excluded.snapshot_ids,is_dirty=excluded.is_dirty",
        params![key, cleaned, ids.join(","), i64::from(partial)],
    );
    if !saved {
        return Err("Could not write Chronicle".to_owned());
    }
    Ok(())
}

fn local_day_start_for(ts: f64) -> Option<f64> {
    let dt = DateTime::from_timestamp(trunc_i64(ts), 0)?.with_timezone(&Local);
    day_start_epoch(dt.date_naive())
}

fn next_local_day_start(day_start: f64) -> Option<f64> {
    let dt = DateTime::from_timestamp(trunc_i64(day_start), 0)?.with_timezone(&Local);
    day_start_epoch(dt.date_naive() + ChronoDuration::days(1))
}

fn day_start_epoch(date: NaiveDate) -> Option<f64> {
    let midnight = date.and_hms_opt(0, 0, 0)?;
    let local = Local
        .from_local_datetime(&midnight)
        .earliest()
        .or_else(|| Local.from_local_datetime(&midnight).latest())?;
    Some(i64_to_f64(local.timestamp()))
}

#[expect(
    clippy::cast_possible_truncation,
    reason = "Unix epoch seconds fit in i64"
)]
fn trunc_i64(v: f64) -> i64 {
    v.trunc() as i64
}

#[expect(
    clippy::cast_precision_loss,
    reason = "Unix epoch seconds fit accurately in f64"
)]
const fn i64_to_f64(v: i64) -> f64 {
    v as f64
}

fn now_epoch() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}
