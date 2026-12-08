use std::error::Error;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_core::FridayHome;
use friday_core::capture::{
    ActivityStore, CaptureService, Reading, SnapshotRecord, filter_snapshot, safe_address,
};
use friday_core::chronicle::{
    Chronicle, StructuredFuture, StructuredModel, activity_summary, read_snapshots,
    recent_activity, search_activity, summarize_days,
};
use friday_core::mcp::tools::call_tool;
use friday_core::memory::Memory;
use friday_platform::{ActivitySource, ForegroundSnapshot, PlatformError, SessionActivity};
use serde_json::{Map, Value, json};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn Error>>;

fn temp_home() -> Result<(TempDir, FridayHome), Box<dyn Error>> {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    Ok((dir, home))
}

struct FakeSource(Mutex<SessionActivity>, Mutex<Option<ForegroundSnapshot>>);

impl ActivitySource for FakeSource {
    fn session(&self) -> SessionActivity {
        *self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn foreground(&self) -> Result<Option<ForegroundSnapshot>, PlatformError> {
        Ok(self
            .1
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone())
    }
}

struct CountingModel(AtomicUsize, String);

impl StructuredModel for CountingModel {
    fn structured<'a>(
        &'a self,
        _model: &'a str,
        _instruction: &'a str,
        _prompt: &'a str,
        _timeout: Duration,
    ) -> StructuredFuture<'a> {
        self.0.fetch_add(1, Ordering::AcqRel);
        let text = self.1.clone();
        Box::pin(async move { Ok(json!({ "summary": text })) })
    }
}

const fn session(unlocked: bool, idle: f64, awake: bool) -> SessionActivity {
    SessionActivity {
        unlocked,
        idle_seconds: Some(idle),
        display_kept_awake: awake,
    }
}

fn snap(app_id: &str, app_name: &str, title: &str) -> ForegroundSnapshot {
    ForegroundSnapshot {
        app_id: app_id.to_owned(),
        app_name: app_name.to_owned(),
        pid: 4242,
        window_id: "w1".to_owned(),
        title: title.to_owned(),
        url: String::new(),
        content: "fn main() { println!(\"hello\"); }".to_owned(),
        focus_role: "text".to_owned(),
        focus_label: "editor".to_owned(),
        focus_secure: false,
        is_private: false,
    }
}

#[test]
fn privacy_rules_filter_sensitive_windows_and_sanitize_urls() {
    let ok = session(true, 5.0, false);
    let base = snap("zed", "Zed", "main.rs - FRIDAY");
    assert!(filter_snapshot(ok, &base, &[], 999, None).is_some());
    assert!(filter_snapshot(session(false, 5.0, false), &base, &[], 999, None).is_none());
    assert!(filter_snapshot(ok, &base, &[], 4242, None).is_none());
    assert!(filter_snapshot(ok, &base, &["zed".to_owned()], 999, None).is_none());
    assert!(
        filter_snapshot(ok, &snap("1password", "1Password", "Vault"), &[], 999, None).is_none()
    );
    assert!(filter_snapshot(ok, &snap("zed", "Zed", "Sign In - GitHub"), &[], 999, None).is_none());
    let mut secure = base.clone();
    secure.focus_secure = true;
    assert!(filter_snapshot(ok, &secure, &[], 999, None).is_none());

    assert!(filter_snapshot(session(true, 360.0, false), &base, &[], 999, None).is_none());
    let meeting = snap("zoom", "Zoom", "Weekly Sync");
    assert!(filter_snapshot(session(true, 360.0, true), &meeting, &[], 999, None).is_some());

    let mut chrome = snap("chrome", "Google Chrome", "Docs");
    chrome.url = "https://docs.rs/tokio/ghp_abcd1234efgh5678?token=secret#top".to_owned();
    let r = filter_snapshot(ok, &chrome, &[], 999, None);
    assert!(r.as_ref().is_some_and(|x| {
        x.domain == "docs.rs" && !x.url.contains("token=secret") && x.url.contains("[redacted]")
    }));
    chrome.is_private = true;
    assert!(filter_snapshot(ok, &chrome, &[], 999, None).is_none());

    assert!(safe_address("https://dnb.no/account", &[]).is_none());
    assert!(safe_address("https://sub.secret.io/a", &["secret.io".to_owned()]).is_none());
    assert!(safe_address("https://user:pass@example.com/a", &[]).is_none());

    let mut term = snap("ghostty", "Ghostty", "zsh");
    term.content = format!("{}TAIL_MARKER", "a".repeat(5_000));
    let tr = filter_snapshot(ok, &term, &[], 999, None);
    assert!(
        tr.as_ref()
            .is_some_and(|x| x.content.len() == 4_000 && x.content.ends_with("TAIL_MARKER"))
    );
}

#[test]
fn activity_store_deduplicates_and_serves_mcp_readers() -> TestResult {
    let (_dir, home) = temp_home()?;
    let base = snap("zed", "Zed", "main.rs - FRIDAY");
    let source = Arc::new(FakeSource(
        Mutex::new(session(true, 5.0, false)),
        Mutex::new(Some(base.clone())),
    ));
    let svc = CaptureService::new(home.clone(), Arc::clone(&source) as Arc<dyn ActivitySource>)?;
    let now = 1_800_000_000.0;
    let _t1 = svc.sample_once(now);
    let _t2 = svc.sample_once(now + 4.0);
    let mut updated = base;
    updated.content = "fn main() { println!(\"updated quantum pipeline\"); }".to_owned();
    *source.1.lock().unwrap_or_else(PoisonError::into_inner) = Some(updated);
    let _t3 = svc.sample_once(now + 8.0);

    let rows = svc.store().rows(
        "SELECT snapshot_id, sighting_count, duration_s FROM snapshots",
        std::iter::empty::<i64>(),
    );
    assert_eq!(rows.len(), 1);
    assert_eq!(
        rows.first()
            .and_then(|r| r.get("sighting_count"))
            .and_then(Value::as_i64),
        Some(3)
    );
    assert_eq!(
        rows.first()
            .and_then(|r| r.get("duration_s"))
            .and_then(Value::as_f64),
        Some(4.0)
    );

    let id = rows
        .first()
        .and_then(|r| r.get("snapshot_id"))
        .and_then(Value::as_i64)
        .ok_or("missing id")?;
    assert!(
        read_snapshots(&home, &id.to_string())
            .to_string()
            .contains("updated quantum pipeline")
    );

    let memory = Memory::new(home.path());
    let mut mcp_args = Map::new();
    mcp_args.insert("ids".to_owned(), Value::String(id.to_string()));
    assert!(
        call_tool(&home, &memory, "friday_snapshots", &mcp_args)?
            .to_string()
            .contains("updated quantum pipeline")
    );

    let _paused = svc.pause_at(Some(10), now);
    assert!(svc.paused_at(now + 60.0) && !svc.paused_at(now + 700.0));
    Ok(())
}

#[tokio::test]
async fn chronicle_summarizes_completed_days_and_skips_clean_rows() -> TestResult {
    let (_dir, home) = temp_home()?;
    let store = ActivityStore::open(&home)?;
    let now = 1_800_100_000.0;
    let r = Reading {
        app: "Zed".to_owned(),
        title: "chronicle.rs".to_owned(),
        url: String::new(),
        domain: String::new(),
        content: "Built Chronicle daily summarizer".to_owned(),
        focus_role: "text".to_owned(),
        focus_name: String::new(),
    };
    let fp = r.fingerprint();
    let rec = SnapshotRecord {
        app: &r.app,
        title: &r.title,
        url: &r.url,
        domain: &r.domain,
        content: &r.content,
        focus_role: &r.focus_role,
        focus_name: &r.focus_name,
        fingerprint: &fp,
        at: now - 86_400.0,
        since: None,
        same_content: false,
    };
    assert!(store.record(&rec));

    let model = CountingModel(
        AtomicUsize::new(0),
        "Worked on Chronicle with key AKIAABCDEFGHIJKLMNOP.".to_owned(),
    );
    summarize_days(&store, &model, false, now).await?;
    summarize_days(&store, &model, false, now).await?;
    assert_eq!(model.0.load(Ordering::Acquire), 1);

    let rows = store.rows(
        "SELECT summary_text, is_dirty FROM chronicle WHERE level='day'",
        std::iter::empty::<i64>(),
    );
    let summary = rows
        .first()
        .and_then(|r| r.get("summary_text"))
        .and_then(Value::as_str)
        .unwrap_or("");
    assert!(summary.contains("[redacted]") && !summary.contains("AKIAABCDEFGHIJKLMNOP"));
    assert_eq!(
        rows.first()
            .and_then(|r| r.get("is_dirty"))
            .and_then(Value::as_i64),
        Some(0)
    );

    let _ok = Chronicle::new().tick_for_selftest(&store, &model).await;
    assert!(
        search_activity(&home, "Chronicle", 30)
            .get("snapshots")
            .is_some()
    );
    assert!(recent_activity(&home, 30).get("activity").is_some());
    assert!(activity_summary(&home, "today").get("summaries").is_some());
    Ok(())
}
