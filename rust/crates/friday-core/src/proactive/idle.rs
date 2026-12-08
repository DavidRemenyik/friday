use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use friday_platform::ActivitySource;

pub struct IdleMonitor {
    source: Arc<dyn ActivitySource>,
    screen_locked_override: Option<AtomicBool>,
    screen_asleep: AtomicBool,
}

impl std::fmt::Debug for IdleMonitor {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("IdleMonitor")
            .field("screen_asleep", &self.screen_asleep.load(Ordering::Acquire))
            .finish_non_exhaustive()
    }
}

impl IdleMonitor {
    pub fn new(source: Arc<dyn ActivitySource>) -> Self {
        Self {
            source,
            screen_locked_override: None,
            screen_asleep: AtomicBool::new(false),
        }
    }

    pub fn is_screen_locked(&self) -> bool {
        if let Some(flag) = &self.screen_locked_override {
            return flag.load(Ordering::Acquire);
        }
        !self.source.session().unlocked
    }

    pub fn is_screen_asleep(&self) -> bool {
        self.screen_asleep.load(Ordering::Acquire)
    }

    pub fn set_screen_asleep(&self, asleep: bool) {
        self.screen_asleep.store(asleep, Ordering::Release);
    }

    pub fn set_locked_for_test(&mut self, locked: bool) {
        self.screen_locked_override = Some(AtomicBool::new(locked));
    }

    pub fn seconds_idle(&self) -> f64 {
        self.source.session().idle_seconds.unwrap_or(0.0).max(0.0)
    }

    pub fn is_user_away(&self, idle_threshold_secs: f64) -> bool {
        self.is_screen_locked()
            || self.is_screen_asleep()
            || self.seconds_idle() >= idle_threshold_secs
    }
}
