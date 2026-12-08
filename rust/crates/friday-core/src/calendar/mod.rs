pub mod browser;
pub mod event;
pub mod format;
mod gate;
mod http;
mod oauth;
mod ops_create;
mod ops_delete;
mod ops_find;
mod ops_mutate;
pub mod selftest;
mod selftest_accounts;
mod selftest_accounts_extra;
mod selftest_book;
mod selftest_calendar;
mod selftest_calendar_extra;
mod selftest_http;
mod selftest_mock;
mod summary;
pub mod types;

use std::collections::HashMap;
use std::fmt;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use jiff::Timestamp;
use jiff::tz::TimeZone;
use serde_json::Value;

use crate::account::auth::{Clock, SystemClock, build_ordinary_http_client};
use crate::account::{BrowserOpener, SecretString};
use crate::connections::turns::{UnavailableBrowserOpener, UserTurns};
use crate::secrets::Secrets;

pub use browser::{LastOpened, day_link, open_day, open_event};
pub use event::{BuiltDraft, build, build_draft};
pub use format::{is_email, parse_iana_zone, parse_local, rfc3339_stamp, say, spoken, system_zone};
pub use selftest::{calendar_selftest, google_calendar_live_selftest};
pub use selftest_accounts::calendar_accounts_selftest;
pub use selftest_book::calendar_book_selftest;
pub use selftest_calendar::google_calendar_selftest;
pub(crate) use selftest_http::read_http_request as read_http_request_for_test;
pub use types::{
    ACCOUNTS_KEY, CLIENT_ID_KEY, CLIENT_SECRET_KEY, CalendarClient, CalendarEndpoints, CalendarRow,
    DEFAULT_API_BASE, DEFAULT_AUTH_URL, DEFAULT_REVOKE_URL, DEFAULT_TOKEN_URL, DOMAINS_KEY,
    LastEvent, PERSONAL_DOMAIN, REFRESH_KEY, SCOPE, csv, scoped, set_client, set_client_cli,
};

use gate::{CachedAccess, PendingGate};

pub(in crate::calendar) struct CalendarState {
    pub(super) last_event: Option<LastEvent>,
    pub(in crate::calendar) pending: Option<PendingGate>,
    pub(in crate::calendar) access: HashMap<String, CachedAccess>,
    pub(super) zone: TimeZone,
}

pub struct GoogleCalendar {
    pub(crate) secrets: Arc<Secrets>,
    pub(crate) turns: Arc<UserTurns>,
    pub(crate) clock: Arc<dyn Clock>,
    pub(crate) browser: Arc<dyn BrowserOpener>,
    pub(crate) http: reqwest::Client,
    pub(crate) endpoints: CalendarEndpoints,
    pub(crate) oauth_timeout: Option<Duration>,
    pub(crate) last_opened: Arc<Mutex<Option<LastOpened>>>,
    pub(in crate::calendar) state: Mutex<CalendarState>,
}

impl fmt::Debug for GoogleCalendar {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("GoogleCalendar")
            .field("endpoints", &self.endpoints)
            .finish_non_exhaustive()
    }
}

impl GoogleCalendar {
    pub fn new(
        secrets: Arc<Secrets>,
        turns: Arc<UserTurns>,
        browser: Option<Arc<dyn BrowserOpener>>,
    ) -> Self {
        let http = build_ordinary_http_client().unwrap_or_else(|_| reqwest::Client::new());
        Self::with_config(
            secrets,
            turns,
            Arc::new(SystemClock),
            browser.unwrap_or_else(|| Arc::new(UnavailableBrowserOpener)),
            http,
            CalendarEndpoints::default(),
            system_zone(),
        )
    }

    pub fn with_config(
        secrets: Arc<Secrets>,
        turns: Arc<UserTurns>,
        clock: Arc<dyn Clock>,
        browser: Arc<dyn BrowserOpener>,
        http: reqwest::Client,
        endpoints: CalendarEndpoints,
        zone: TimeZone,
    ) -> Self {
        Self {
            secrets,
            turns,
            clock,
            browser,
            http,
            endpoints,
            oauth_timeout: None,
            last_opened: Arc::new(Mutex::new(None)),
            state: Mutex::new(CalendarState {
                last_event: None,
                pending: None,
                access: HashMap::new(),
                zone,
            }),
        }
    }

    pub fn set_oauth_timeout(&mut self, timeout: Duration) {
        self.oauth_timeout = Some(timeout);
    }

    pub fn domain(email: &str) -> String {
        email
            .rsplit_once('@')
            .map(|(_, d)| d.to_lowercase())
            .unwrap_or_default()
    }

    pub fn accounts(&self) -> Vec<String> {
        self.names(ACCOUNTS_KEY)
            .into_iter()
            .filter(|acc| {
                self.secrets
                    .read(&scoped(REFRESH_KEY, acc))
                    .is_some_and(|s| !s.expose().is_empty())
            })
            .collect()
    }

    pub fn connected(&self) -> bool {
        !self.accounts().is_empty()
    }

    pub fn client_domains(&self) -> Vec<String> {
        self.names(DOMAINS_KEY)
    }

    pub fn has_client(&self) -> bool {
        !self.client_domains().is_empty()
    }

    pub fn client_for(&self, domain: &str) -> Option<CalendarClient> {
        let id = self
            .secrets
            .read(&scoped(CLIENT_ID_KEY, domain))
            .map(|s| s.expose().to_owned())
            .filter(|s| !s.is_empty())?;
        let secret = self
            .secrets
            .read(&scoped(CLIENT_SECRET_KEY, domain))
            .unwrap_or_else(|| SecretString::new(""));
        Some(CalendarClient { id, secret })
    }

    pub fn open_day_tool(&self, args: &Value) -> Value {
        let zone = self.zone();
        open_day(args, &zone, self.browser.as_ref(), &self.last_opened)
    }

    pub fn set_zone(&self, zone: TimeZone) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.zone = zone;
    }

    pub fn zone(&self) -> TimeZone {
        self.state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .zone
            .clone()
    }

    pub fn last_event(&self) -> Option<LastEvent> {
        self.state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .last_event
            .clone()
    }

    pub fn set_last_opened(&self, item: Option<LastOpened>) {
        let mut guard = self
            .last_opened
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        *guard = item;
    }

    pub fn last_opened(&self) -> Option<LastOpened> {
        self.last_opened
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }

    pub(crate) fn set_last_event(&self, event: Option<LastEvent>) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.last_event = event;
    }

    pub(crate) fn now_ts(&self) -> Timestamp {
        Timestamp::try_from(self.clock.now()).unwrap_or(Timestamp::UNIX_EPOCH)
    }
}
