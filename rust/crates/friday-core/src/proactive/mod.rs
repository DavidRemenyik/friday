pub mod idle;
mod scheduler;
pub mod selftest;
mod store;
pub mod time;
pub mod tools;

use std::path::PathBuf;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use tokio::task::AbortHandle;

use crate::chronicle::StructuredModel;
use crate::home::FridayHome;
use crate::memory::Memory;

pub use idle::IdleMonitor;
pub use selftest::selftest;
pub use store::{ProactiveMessage, ProactiveSettings, Reminder};
pub use time::{format_local, next_date, now_epoch, valid_time};
pub use tools::is_proactive_tool;

use store::{StoreData, load_store, save_store};

const CHECK_INTERVAL_SECS: u64 = 30;
const MAX_NUDGES_PER_DAY: usize = 4;
const MAX_HISTORY: usize = 100;

pub type DeliverFn = Arc<dyn Fn(&str) + Send + Sync>;

pub struct ProactiveService {
    home: FridayHome,
    file: PathBuf,
    store: Mutex<StoreData>,
    deliver: Mutex<Option<DeliverFn>>,
    model: Mutex<Option<Arc<dyn StructuredModel>>>,
    memory: Mutex<Option<Arc<Memory>>>,
    checking: Arc<AtomicBool>,
    task: Mutex<Option<AbortHandle>>,
}

impl std::fmt::Debug for ProactiveService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ProactiveService")
            .field("file", &self.file)
            .finish_non_exhaustive()
    }
}

impl ProactiveService {
    pub fn open(home: FridayHome) -> Self {
        let file = home.join("proactive.json");
        Self::open_file(home, file)
    }

    pub fn open_file(home: FridayHome, file: PathBuf) -> Self {
        let data = load_store(&file);
        Self {
            home,
            file,
            store: Mutex::new(data),
            deliver: Mutex::new(None),
            model: Mutex::new(None),
            memory: Mutex::new(None),
            checking: Arc::new(AtomicBool::new(false)),
            task: Mutex::new(None),
        }
    }

    pub fn set_handlers(
        &self,
        deliver: DeliverFn,
        model: Option<Arc<dyn StructuredModel>>,
        memory: Option<Arc<Memory>>,
    ) {
        *self.deliver.lock().unwrap_or_else(PoisonError::into_inner) = Some(deliver);
        *self.model.lock().unwrap_or_else(PoisonError::into_inner) = model;
        *self.memory.lock().unwrap_or_else(PoisonError::into_inner) = memory;
    }

    pub fn start(
        self: &Arc<Self>,
        deliver: DeliverFn,
        model: Arc<dyn StructuredModel>,
        memory: Option<Arc<Memory>>,
    ) {
        self.set_handlers(deliver, Some(model), memory);
        let mut guard = self.task.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(prev) = guard.take() {
            prev.abort();
        }
        let svc = Arc::clone(self);
        let handle = tokio::spawn(async move {
            let mut interval = tokio::time::interval(Duration::from_secs(CHECK_INTERVAL_SECS));
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
            loop {
                interval.tick().await;
                svc.check(now_epoch()).await;
            }
        });
        *guard = Some(handle.abort_handle());
    }

    pub fn stop(&self) {
        let mut guard = self.task.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(handle) = guard.take() {
            handle.abort();
        }
    }

    pub fn reminders(&self) -> Vec<Reminder> {
        self.reload();
        let mut list = self
            .store
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .reminders
            .clone();
        list.sort_by(|a, b| a.at.total_cmp(&b.at));
        list
    }

    pub fn settings(&self) -> ProactiveSettings {
        self.reload();
        self.store
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .settings
            .clone()
    }

    pub fn history(&self) -> Vec<ProactiveMessage> {
        self.reload();
        self.store
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .history
            .clone()
    }

    pub fn set_morning_brief(&self, enabled: bool) -> bool {
        let mut s = self.settings();
        s.morning_brief = enabled;
        self.update_settings(s)
    }

    pub fn set_evening_wrap(&self, enabled: bool) -> bool {
        let mut s = self.settings();
        s.evening_wrap = enabled;
        self.update_settings(s)
    }

    pub fn update_settings(&self, settings: ProactiveSettings) -> bool {
        self.reload();
        let mut next = self.snapshot_store();
        next.settings = settings;
        self.persist(next)
    }

    pub(super) fn add_reminder(&self, reminder: Reminder) -> bool {
        self.reload();
        let mut next = self.snapshot_store();
        next.reminders.push(reminder);
        self.persist(next)
    }

    pub fn cancel(&self, id: &str) -> bool {
        self.reload();
        let mut next = self.snapshot_store();
        let Some(idx) = next.reminders.iter().position(|r| r.id == id) else {
            return false;
        };
        next.reminders.remove(idx);
        self.persist(next)
    }

    pub fn nudge(&self, text: &str, now: f64) -> bool {
        self.reload();
        let next = self.snapshot_store();
        if !next.settings.nudges {
            return false;
        }
        let today_count = next
            .history
            .iter()
            .filter(|m| m.kind == "nudge" && time::same_local_day(m.at, now))
            .take(MAX_NUDGES_PER_DAY)
            .count();
        if today_count >= MAX_NUDGES_PER_DAY {
            return false;
        }
        self.record(text, "nudge", now, next)
    }

    fn record(&self, text: &str, kind: &str, at: f64, mut next: StoreData) -> bool {
        let deliver = self
            .deliver
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone();
        let Some(deliver) = deliver else {
            return false;
        };
        next.history.push(ProactiveMessage {
            at,
            kind: kind.to_owned(),
            text: text.to_owned(),
        });
        if next.history.len() > MAX_HISTORY {
            let drain = next.history.len().saturating_sub(MAX_HISTORY);
            next.history.drain(..drain);
        }
        if !self.persist(next) {
            return false;
        }
        deliver(text);
        true
    }

    fn snapshot_store(&self) -> StoreData {
        self.store
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }

    fn reload(&self) {
        if self.file.exists() {
            let fresh = load_store(&self.file);
            *self.store.lock().unwrap_or_else(PoisonError::into_inner) = fresh;
        }
    }

    fn persist(&self, next: StoreData) -> bool {
        if !save_store(&self.file, self.home.path(), &next) {
            return false;
        }
        *self.store.lock().unwrap_or_else(PoisonError::into_inner) = next;
        true
    }
}
