use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

pub const MIN_TICK_INTERVAL: Duration = Duration::from_secs(60);

pub trait Clock: Send + Sync + std::fmt::Debug {
    fn now(&self) -> Duration;
}

#[derive(Debug)]
pub struct SystemClock {
    start: Instant,
}

impl Default for SystemClock {
    fn default() -> Self {
        Self::new()
    }
}

impl SystemClock {
    pub fn new() -> Self {
        Self {
            start: Instant::now(),
        }
    }
}

impl Clock for SystemClock {
    fn now(&self) -> Duration {
        self.start.elapsed()
    }
}

#[derive(Debug, Default)]
pub struct ManualClock {
    millis: AtomicU64,
}

impl ManualClock {
    pub fn new(initial: Duration) -> Self {
        let initial_ms = u64::try_from(initial.as_millis()).unwrap_or(u64::MAX);
        Self {
            millis: AtomicU64::new(initial_ms),
        }
    }

    pub fn advance(&self, delta: Duration) {
        let add_ms = u64::try_from(delta.as_millis()).unwrap_or(u64::MAX);
        let mut cur = self.millis.load(Ordering::SeqCst);
        while let Err(next) = self.millis.compare_exchange(
            cur,
            cur.saturating_add(add_ms),
            Ordering::SeqCst,
            Ordering::SeqCst,
        ) {
            cur = next;
        }
    }
}

impl Clock for ManualClock {
    fn now(&self) -> Duration {
        Duration::from_millis(self.millis.load(Ordering::SeqCst))
    }
}

#[derive(Debug, Clone)]
pub struct TickTracker {
    interval: Duration,
    last_tick: Option<Duration>,
}

impl TickTracker {
    pub fn new(requested_seconds: f64) -> Self {
        let clamped = if requested_seconds.is_finite() {
            requested_seconds.max(MIN_TICK_INTERVAL.as_secs_f64())
        } else {
            MIN_TICK_INTERVAL.as_secs_f64()
        };
        Self {
            interval: Duration::from_secs_f64(clamped),
            last_tick: None,
        }
    }

    pub const fn interval(&self) -> Duration {
        self.interval
    }

    pub fn is_due(&self, now: Duration) -> bool {
        match self.last_tick {
            None => true,
            Some(last) => now.saturating_sub(last) >= self.interval,
        }
    }

    pub fn mark_ticked(&mut self, now: Duration) {
        self.last_tick = Some(now);
    }
}
