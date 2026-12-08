use std::collections::HashSet;
use std::sync::Arc;
use std::time::Duration;

use serde_json::{Value, json};

use crate::account::Account;
use crate::chronicle::{
    Chronicle, StructuredFuture, StructuredModel, VertexStructuredModel, search_activity,
};
use crate::home::FridayHome;
use crate::mask::mask_secrets;
use crate::model::Vertex;
use crate::proactive::time::new_uuid_v4;
use crate::provider::Provider;
use crate::settings::Settings;

use super::{ActivityStore, Reading, SnapshotRecord, now_epoch};

struct StubChronicleModel;

impl StructuredModel for StubChronicleModel {
    fn structured<'a>(
        &'a self,
        _model: &'a str,
        _instruction: &'a str,
        prompt: &'a str,
        _timeout: Duration,
    ) -> StructuredFuture<'a> {
        let summary = if prompt.contains("Friday Capture Fixture") {
            "Worked on Friday Capture Fixture verification in TextEdit and Finder."
        } else {
            "Reviewed desktop activity."
        };
        Box::pin(async move { Ok(json!({ "summary": summary })) })
    }
}

fn verify_masking() -> bool {
    let google_key = format!("Google AIza{} ya29.fakeToken123456", "A".repeat(35));
    let samples = [
        (
            "JWT",
            "JWT eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJkdW1teSJ9.fakeSignature",
        ),
        ("AWS", "AWS AKIAABCDEFGHIJKLMNOP"),
        (
            "GitHub",
            "GitHub ghp_abcd1234efgh5678 github_pat_abcd1234efgh5678",
        ),
        ("Slack", "Slack xoxb-1234567890-sample"),
        ("Google", google_key.as_str()),
        (
            "Key",
            "Key -----BEGIN PRIVATE KEY-----\nfixture\n-----END PRIVATE KEY-----",
        ),
        ("Card", "Card 4111 1111 1111 1111"),
        ("IBAN", "IBAN GB82 WEST 1234 5698 7654 32"),
    ];
    let mut masking_ok = true;
    for (label, before) in samples {
        let after = mask_secrets(before);
        println!("mask before: {before}\nmask after:  {after}");
        let second = if matches!(label, "GitHub" | "Google") {
            " [redacted]"
        } else {
            ""
        };
        masking_ok = masking_ok && after == format!("{label} [redacted]{second}");
    }
    let control = "Not a card: 4111 1111 1111 1112";
    println!("mask control: {}", mask_secrets(control));
    masking_ok && mask_secrets(control) == control
}

pub async fn selftest(home: &FridayHome, settings: &Arc<Settings>, args: &[String]) -> bool {
    let masking_ok = verify_masking();

    let Ok(store) = ActivityStore::open(home) else {
        println!("capture: could not open activity.sqlite");
        return false;
    };
    let short_id: String = new_uuid_v4().chars().take(8).collect();
    let fixture_name = format!("Friday Capture Fixture {short_id}");
    let readings = [
        Reading {
            app: "TextEdit".to_owned(),
            title: format!("{fixture_name}.txt"),
            url: String::new(),
            domain: String::new(),
            content: "Capture verification with synthetic activity.\n\
                      TODO: Audit the fixture snapshots tomorrow.\n\
                      I committed to sending the capture verification report Friday."
                .to_owned(),
            focus_role: "AXTextArea".to_owned(),
            focus_name: String::new(),
        },
        Reading {
            app: "Finder".to_owned(),
            title: fixture_name.clone(),
            url: String::new(),
            domain: String::new(),
            content: format!("{fixture_name}.txt"),
            focus_role: "AXOutline".to_owned(),
            focus_name: String::new(),
        },
    ];
    let start = now_epoch() - 30.0;
    for (idx, reading) in readings.iter().enumerate() {
        let fp = reading.fingerprint();
        for step in 0..3u32 {
            let at = start + f64::from(u32::try_from(idx).unwrap_or(0) * 12 + step * 4);
            let _ok = store.record(&SnapshotRecord {
                app: &reading.app,
                title: &reading.title,
                url: &reading.url,
                domain: &reading.domain,
                content: &reading.content,
                focus_role: &reading.focus_role,
                focus_name: &reading.focus_name,
                fingerprint: &fp,
                at,
                since: (step > 0).then_some(at - 4.0),
                same_content: step > 0,
            });
        }
    }
    let recorded = store_report(&store);
    let results = search_activity(home, &fixture_name, 30);
    let hits = results
        .get("snapshots")
        .and_then(Value::as_array)
        .map_or(0, Vec::len);
    println!("FTS snapshot matches: {hits}");

    let chronicle = Chronicle::new();
    let summarized = if args.iter().any(|a| a == "--live") {
        if let Some(model) = live_model(home, settings) {
            chronicle.tick_for_selftest(&store, model.as_ref()).await
        } else {
            println!("capture: --live requires a signed-in account.json in FRIDAY_HOME");
            false
        }
    } else {
        chronicle
            .tick_for_selftest(&store, &StubChronicleModel)
            .await
    };
    let summaries = store.rows(
        "SELECT summary_text FROM chronicle WHERE level='day' ORDER BY period_key",
        std::iter::empty::<i64>(),
    );
    for row in &summaries {
        println!(
            "summary: {}",
            row.get("summary_text")
                .and_then(Value::as_str)
                .unwrap_or("")
        );
    }
    println!("masking={masking_ok} summarized={summarized}");
    masking_ok && recorded && hits >= 2 && summarized && !summaries.is_empty()
}

pub(super) fn store_report(store: &ActivityStore) -> bool {
    let snapshots = store.rows(
        "SELECT app,window_title AS title,sighting_count,duration_s FROM snapshots ORDER BY snapshot_id",
        std::iter::empty::<i64>(),
    );
    println!("snapshots:");
    for row in &snapshots {
        println!("{row}");
    }
    let apps: HashSet<&str> = snapshots
        .iter()
        .filter_map(|r| r.get("app").and_then(Value::as_str))
        .collect();
    let deduped = snapshots
        .iter()
        .any(|r| r.get("sighting_count").and_then(Value::as_i64).unwrap_or(0) > 1);
    println!("distinct_apps={} deduped={deduped}", apps.len());
    apps.len() >= 2 && deduped
}

fn live_model(home: &FridayHome, settings: &Arc<Settings>) -> Option<Arc<dyn StructuredModel>> {
    let account = Arc::new(Account::from_home_and_settings(home, Arc::clone(settings)).ok()?);
    let provider = Arc::new(Provider::from_home(home, Some(account)).ok()?);
    Some(Arc::new(VertexStructuredModel::new(Vertex::new(provider))))
}
