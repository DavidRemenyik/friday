mod lists;
mod live_fixture;
pub mod privacy;
pub mod selftest;
mod selftest_live;
pub mod settings;
pub mod store;

use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_platform::ActivitySource;
use tokio::task::AbortHandle;

use crate::chronicle::{Chronicle, StructuredModel};
use crate::error::CoreError;
use crate::home::FridayHome;

pub use privacy::{Reading, clean, filter_snapshot, safe_address};
pub use selftest::selftest;
pub use selftest_live::live_selftest;
pub use settings::{
    CaptureSettings, INDEFINITE_PAUSE, platform_activity_source, run_pause_capture,
};
pub use store::{ActivityStore, SnapshotRecord};

pub(crate) use settings::now_epoch;

const NORMAL_POLL_SECS: u64 = 6;
const FIXTURE_POLL_SECS: u64 = 1;
const CHRONICLE_TICK_SECS: f64 = 60.0;
const CONTINUITY_MAX_SECS: f64 = 9.0;

struct CaptureState {
    settings: CaptureSettings,
    generation: u64,
    previous: Option<(Reading, f64)>,
    test_fixture: Option<String>,
    tick_after: f64,
    task: Option<AbortHandle>,
}

pub struct CaptureService {
    home: FridayHome,
    store: Arc<ActivityStore>,
    source: Arc<dyn ActivitySource>,
    chronicle: Arc<Chronicle>,
    state: Mutex<CaptureState>,
}

impl std::fmt::Debug for CaptureService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("CaptureService")
            .field("home", &self.home)
            .finish_non_exhaustive()
    }
}

impl CaptureService {
    pub fn new(home: FridayHome, source: Arc<dyn ActivitySource>) -> Result<Self, CoreError> {
        let store = Arc::new(ActivityStore::open(&home)?);
        let settings = CaptureSettings::load(&home);
        Ok(Self {
            home,
            store,
            source,
            chronicle: Arc::new(Chronicle::new()),
            state: Mutex::new(CaptureState {
                settings,
                generation: 0,
                previous: None,
                test_fixture: None,
                tick_after: 0.0,
                task: None,
            }),
        })
    }

    pub fn store(&self) -> &Arc<ActivityStore> {
        &self.store
    }

    pub fn home(&self) -> &FridayHome {
        &self.home
    }

    pub fn paused(&self) -> bool {
        self.paused_at(now_epoch())
    }

    pub fn paused_at(&self, now: f64) -> bool {
        let settings = CaptureSettings::load(&self.home);
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.settings = settings;
        guard.settings.paused_at(now)
    }

    pub fn ignore_list(&self) -> Vec<String> {
        self.state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .settings
            .ignored
            .clone()
    }

    pub fn set_ignore_list(&self, entries: Vec<String>) {
        let cleaned = entries
            .into_iter()
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty())
            .collect();
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.settings.ignored = cleaned;
        guard.generation = guard.generation.saturating_add(1);
        guard.previous = None;
        let _saved = guard.settings.save(&self.home);
    }

    pub fn pause(&self, minutes: Option<i64>) -> bool {
        self.pause_at(minutes, now_epoch())
    }

    pub fn pause_at(&self, minutes: Option<i64>, now: f64) -> bool {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.settings.paused_until = Some(match minutes {
            #[expect(
                clippy::cast_precision_loss,
                reason = "pause minutes convert cleanly to seconds"
            )]
            Some(mins) => now + (mins.max(0) as f64) * 60.0,
            None => INDEFINITE_PAUSE,
        });
        guard.generation = guard.generation.saturating_add(1);
        guard.previous = None;
        let _saved = guard.settings.save(&self.home);
        guard.settings.paused_at(now)
    }

    pub fn front(&self) -> Option<Reading> {
        let now = now_epoch();
        let ignored = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard.settings = CaptureSettings::load(&self.home);
            if guard.settings.paused_at(now) {
                return None;
            }
            guard.settings.ignored.clone()
        };
        let session = self.source.session();
        let snapshot = self.source.foreground().ok().flatten()?;
        filter_snapshot(session, &snapshot, &ignored, std::process::id(), None)
    }

    pub fn start(
        self: &Arc<Self>,
        model: Option<Arc<dyn StructuredModel>>,
        test_fixture: Option<String>,
    ) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.task.is_some() {
            return;
        }
        let period = Duration::from_secs(if test_fixture.is_some() {
            FIXTURE_POLL_SECS
        } else {
            NORMAL_POLL_SECS
        });
        guard.test_fixture = test_fixture;
        let svc = Arc::clone(self);
        let handle = tokio::spawn(async move {
            let mut interval = tokio::time::interval(period);
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
            loop {
                interval.tick().await;
                let should_tick = svc.sample_once(now_epoch());
                if should_tick && let Some(ref model) = model {
                    let chronicle = Arc::clone(&svc.chronicle);
                    let store = Arc::clone(&svc.store);
                    let model = Arc::clone(model);
                    tokio::spawn(async move {
                        let _ok = chronicle.tick(&store, model.as_ref()).await;
                    });
                }
            }
        });
        guard.task = Some(handle.abort_handle());
    }

    pub fn stop(&self) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(handle) = guard.task.take() {
            handle.abort();
        }
        guard.generation = guard.generation.saturating_add(1);
        guard.previous = None;
    }

    pub fn sample_once(&self, now: f64) -> bool {
        let (version, ignored, fixture, run_chronicle) = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard.settings = CaptureSettings::load(&self.home);
            if guard.settings.paused_at(now) {
                return false;
            }
            let due = guard.test_fixture.is_none() && now >= guard.tick_after;
            if due {
                guard.tick_after = now + CHRONICLE_TICK_SECS;
            }
            (
                guard.generation,
                guard.settings.ignored.clone(),
                guard.test_fixture.clone(),
                due,
            )
        };
        let session = self.source.session();
        let reading = self.source.foreground().ok().flatten().and_then(|snap| {
            filter_snapshot(
                session,
                &snap,
                &ignored,
                std::process::id(),
                fixture.as_deref(),
            )
        });
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.generation != version {
            return run_chronicle;
        }
        let Some(reading) = reading else {
            guard.previous = None;
            return run_chronicle;
        };
        if !self.source.session().unlocked {
            guard.previous = None;
            return run_chronicle;
        }
        let (since, same_content) = match guard.previous.as_ref() {
            Some((old, prev_at)) => {
                let delta = now - prev_at;
                let contiguous = old.app == reading.app
                    && old.domain == reading.domain
                    && old.title == reading.title
                    && old.url == reading.url
                    && (0.0..=CONTINUITY_MAX_SECS).contains(&delta);
                (contiguous.then_some(*prev_at), old == &reading)
            }
            None => (None, false),
        };
        let fingerprint = reading.fingerprint();
        let _recorded = self.store.record(&SnapshotRecord {
            app: &reading.app,
            title: &reading.title,
            url: &reading.url,
            domain: &reading.domain,
            content: &reading.content,
            focus_role: &reading.focus_role,
            focus_name: &reading.focus_name,
            fingerprint: &fingerprint,
            at: now,
            since,
            same_content,
        });
        guard.previous = Some((reading, now));
        run_chronicle
    }

    pub fn settings_path(&self) -> PathBuf {
        self.home.join("capture.json")
    }
}
