#![expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]

use chrono::{TimeZone as _, Utc};
use friday_core::FridayHome;
use friday_core::voice::latency::{
    LatencyTracker, Milliseconds, Phase, PhaseKind, Timestamp, Turn, TurnDetails,
};
use serde_json::{Value, json};
use uuid::Uuid;

#[test]
fn persists_swift_latency_shape_newest_first_and_caps_history() {
    let scratch = tempfile::tempdir().unwrap();
    let home = FridayHome::resolve_with(scratch.path().to_str(), None).unwrap();
    let mut tracker = LatencyTracker::load(&home).unwrap();
    let date = Utc.with_ymd_and_hms(2001, 1, 1, 0, 0, 1).single().unwrap();
    let phase_id = Uuid::from_u128(42);
    let phase = Phase::new(
        phase_id,
        PhaseKind::Cloud,
        Milliseconds(-1),
        Milliseconds(0),
    );
    for id in 1..=21 {
        tracker
            .record(Turn::new(
                Uuid::from_u128(id),
                Timestamp::from(date),
                TurnDetails {
                    mode: "cloud".to_owned(),
                    model: "gemini-4-live".to_owned(),
                    total: Milliseconds(0),
                    phases: vec![phase.clone()],
                },
            ))
            .unwrap();
    }

    let stored = std::fs::read(home.join("latency.json")).unwrap();
    let wire: Vec<Value> = serde_json::from_slice(&stored).unwrap();
    assert_eq!(
        wire.first(),
        Some(&json!({
            "id":"00000000-0000-0000-0000-000000000015", "timestamp":1.0,
            "mode":"cloud","model":"gemini-4-live","totalMs":1,
            "phases":[{"id":"00000000-0000-0000-0000-00000000002a",
                "kind":"cloud","startMs":0,"durationMs":1}]
        }))
    );
    let reloaded = LatencyTracker::load(&home).unwrap();
    let ids: Vec<_> = reloaded
        .turns()
        .iter()
        .map(|turn| turn.id.as_u128())
        .collect();
    assert_eq!(ids, (2..=21).rev().collect::<Vec<_>>());
}
