use std::sync::{Mutex, OnceLock, PoisonError};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use regex::Regex;
use url::Url;

use crate::account::BrowserOpener;

#[derive(Debug)]
pub struct UserTurns {
    last: Mutex<SystemTime>,
}

impl Default for UserTurns {
    fn default() -> Self {
        Self::new()
    }
}

impl UserTurns {
    pub fn new() -> Self {
        Self {
            last: Mutex::new(UNIX_EPOCH),
        }
    }

    pub fn heard(&self) {
        self.heard_at(SystemTime::now());
    }

    pub fn heard_at(&self, at: SystemTime) {
        let mut guard = self.last.lock().unwrap_or_else(PoisonError::into_inner);
        *guard = at;
    }

    pub fn last(&self) -> SystemTime {
        *self.last.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn since_epoch_secs(at: SystemTime) -> i64 {
        match at.duration_since(UNIX_EPOCH) {
            Ok(d) => i64::try_from(d.as_secs()).unwrap_or(i64::MAX),
            Err(err) => {
                let secs = i64::try_from(err.duration().as_secs()).unwrap_or(i64::MAX);
                secs.saturating_neg()
            }
        }
    }

    pub fn from_epoch_secs(secs: i64) -> SystemTime {
        if secs >= 0 {
            UNIX_EPOCH + Duration::from_secs(secs.unsigned_abs())
        } else {
            UNIX_EPOCH
                .checked_sub(Duration::from_secs(secs.unsigned_abs()))
                .unwrap_or(UNIX_EPOCH)
        }
    }
}

#[derive(Debug, Default, Clone, Copy)]
pub struct UnavailableBrowserOpener;

impl BrowserOpener for UnavailableBrowserOpener {
    fn open_url(&self, _url: &Url) -> Result<(), String> {
        Err("Browser opener is not wired in this environment.".to_owned())
    }
}

pub fn rfc3986_encode(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for byte in value.bytes() {
        let unreserved = byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~');
        if unreserved {
            out.push(char::from(byte));
        } else {
            use std::fmt::Write as _;
            let _written = write!(&mut out, "%{byte:02X}");
        }
    }
    out
}

pub fn plain_text_from_html(html: &str) -> String {
    static BLOCK_DROP: OnceLock<Option<Regex>> = OnceLock::new();
    static LINE_BREAK: OnceLock<Option<Regex>> = OnceLock::new();
    static TAG: OnceLock<Option<Regex>> = OnceLock::new();
    static HSPACE: OnceLock<Option<Regex>> = OnceLock::new();
    static BLANKS: OnceLock<Option<Regex>> = OnceLock::new();

    let mut text = html.to_owned();
    if let Some(re) = BLOCK_DROP.get_or_init(|| {
        Regex::new(r"(?is)<(script|style|noscript|svg)[^>]*>[\s\S]*?</(script|style|noscript|svg)>")
            .ok()
    }) {
        text = re.replace_all(&text, "").into_owned();
    }
    if let Some(re) =
        LINE_BREAK.get_or_init(|| Regex::new(r"(?i)<br\s*/?>|</p>|</div>|</li>|</h[1-6]>").ok())
    {
        text = re.replace_all(&text, "\n").into_owned();
    }
    if let Some(re) = TAG.get_or_init(|| Regex::new(r"<[^>]+>").ok()) {
        text = re.replace_all(&text, "").into_owned();
    }
    for (entity, ch) in [
        ("&nbsp;", " "),
        ("&lt;", "<"),
        ("&gt;", ">"),
        ("&quot;", "\""),
        ("&#39;", "'"),
        ("&amp;", "&"),
    ] {
        text = text.replace(entity, ch);
    }
    if let Some(re) = HSPACE.get_or_init(|| Regex::new(r"[ \t]+").ok()) {
        text = re.replace_all(&text, " ").into_owned();
    }
    if let Some(re) = BLANKS.get_or_init(|| Regex::new(r"\s*\n\s*\n\s*").ok()) {
        text = re.replace_all(&text, "\n\n").into_owned();
    }
    text.trim().to_owned()
}
