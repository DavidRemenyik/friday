use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Mutex, PoisonError};

use friday_core::account::{AccountChangeHook, BrowserOpener};
use url::Url;

pub(crate) struct RecordingBrowser {
    opened: Mutex<Vec<Url>>,
    fail_with: Option<&'static str>,
}

impl RecordingBrowser {
    pub(crate) fn ok() -> Self {
        Self {
            opened: Mutex::new(Vec::new()),
            fail_with: None,
        }
    }

    pub(crate) fn failing(msg: &'static str) -> Self {
        Self {
            opened: Mutex::new(Vec::new()),
            fail_with: Some(msg),
        }
    }

    pub(crate) fn urls(&self) -> Vec<Url> {
        self.opened
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }
}

impl BrowserOpener for RecordingBrowser {
    fn open_url(&self, url: &Url) -> Result<(), String> {
        self.opened
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(url.clone());
        match self.fail_with {
            Some(err) => Err(err.to_owned()),
            None => Ok(()),
        }
    }
}

pub(crate) struct CountingHook(pub(crate) AtomicUsize);

impl AccountChangeHook for CountingHook {
    fn account_changed(&self) {
        self.0.fetch_add(1, Ordering::SeqCst);
    }
}
