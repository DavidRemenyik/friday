use friday_platform::{ForegroundSnapshot, SessionActivity};
use sha2::{Digest, Sha256};
use url::Url;

use crate::mask::mask_secrets;

pub use super::lists::{
    BROWSER_NAMES, IDLE_CUTOFF_SECS, MEETING_APPS, PASSWORD_APPS, TERMINAL_APPS,
    TERMINAL_TAIL_CHARS, is_finance, is_sensitive,
};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Reading {
    pub app: String,
    pub title: String,
    pub url: String,
    pub domain: String,
    pub content: String,
    pub focus_role: String,
    pub focus_name: String,
}

impl Reading {
    pub fn fingerprint(&self) -> String {
        let encoded = serde_json::to_vec(&[
            &self.app,
            &self.title,
            &self.url,
            &self.domain,
            &self.content,
        ])
        .unwrap_or_default();
        let digest = Sha256::digest(&encoded);
        let mut hex = String::with_capacity(digest.len() * 2);
        for byte in digest {
            use std::fmt::Write as _;
            let _written = write!(hex, "{byte:02x}");
        }
        hex
    }
}

pub fn filter_snapshot(
    session: SessionActivity,
    snapshot: &ForegroundSnapshot,
    ignored: &[String],
    self_pid: u32,
    test_fixture: Option<&str>,
) -> Option<Reading> {
    if !session.unlocked || (self_pid != 0 && snapshot.pid == self_pid) {
        return None;
    }
    let id = snapshot.app_id.trim().to_lowercase();
    let name = snapshot.app_name.trim();
    if name.is_empty() && id.is_empty() {
        return None;
    }
    let app_key = format!("{id} {}", name.to_lowercase());
    if PASSWORD_APPS.iter().any(|pw| app_key.contains(pw))
        || ignored
            .iter()
            .any(|e| e.eq_ignore_ascii_case(&id) || e.eq_ignore_ascii_case(name))
    {
        return None;
    }
    if test_fixture.is_none()
        && session
            .idle_seconds
            .is_some_and(|idle| idle > IDLE_CUTOFF_SECS)
        && !(MEETING_APPS.contains(&id.as_str()) && session.display_kept_awake)
    {
        return None;
    }
    if let Some(prefix) = test_fixture
        && !snapshot.title.starts_with(prefix)
    {
        return None;
    }
    if snapshot.focus_secure
        || contains_ascii_ci(&snapshot.focus_role, "secure")
        || contains_ascii_ci(&snapshot.focus_role, "password")
        || is_sensitive(&format!("{} {}", snapshot.title, snapshot.focus_label))
    {
        return None;
    }

    let mut url = String::new();
    let mut domain = String::new();
    let mut content = snapshot.content.clone();

    if BROWSER_NAMES.iter().any(|b| app_key.contains(b)) {
        if snapshot.is_private {
            return None;
        }
        (url, domain) = safe_address(&snapshot.url, ignored)?;
    } else {
        if !snapshot.url.is_empty()
            && Url::parse(&snapshot.url)
                .ok()
                .map(|u| u.scheme().to_ascii_lowercase())
                .as_deref()
                != Some("file")
        {
            (url, domain) = safe_address(&snapshot.url, ignored)?;
        }
        if TERMINAL_APPS.contains(&id.as_str()) {
            content = suffix_chars(&content, TERMINAL_TAIL_CHARS);
        }
    }

    Some(Reading {
        app: clean(if name.is_empty() { &id } else { name }, 200),
        title: clean(&snapshot.title, 500),
        url: clean(&url, 1500),
        domain: clean(&domain, 300),
        content: clean(&content, 12_000),
        focus_role: clean(&snapshot.focus_role, 60),
        focus_name: clean(&snapshot.focus_label, 200),
    })
}

pub fn safe_address(raw: &str, ignored: &[String]) -> Option<(String, String)> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let normalized = if trimmed.contains("://") {
        trimmed.to_owned()
    } else {
        format!("https://{trimmed}")
    };
    let mut parsed = Url::parse(&normalized).ok()?;
    let scheme = parsed.scheme().to_ascii_lowercase();
    if scheme != "http" && scheme != "https" {
        return None;
    }
    let host = parsed
        .host_str()?
        .to_lowercase()
        .trim_matches('.')
        .to_owned();
    if host.is_empty() || !parsed.username().is_empty() || parsed.password().is_some() {
        return None;
    }
    if is_sensitive(&percent_decode(&normalized)) || is_finance(&host) {
        return None;
    }
    if ignored.iter().any(|item| {
        let key = item.trim().to_lowercase();
        let key = key.trim_matches('.');
        !key.is_empty() && (host == key || host.ends_with(&format!(".{key}")))
    }) {
        return None;
    }
    parsed.set_query(None);
    parsed.set_fragment(None);
    let masked_path = mask_secrets(parsed.path());
    parsed.set_path(&masked_path);
    let _set = parsed.set_host(Some(&host));
    Some((parsed.to_string(), host))
}

pub fn clean(text: &str, limit: usize) -> String {
    let stripped = text.replace('\0', "");
    mask_secrets(&stripped).chars().take(limit).collect()
}

fn contains_ascii_ci(haystack: &str, needle: &str) -> bool {
    haystack.to_ascii_lowercase().contains(needle)
}

fn suffix_chars(text: &str, max_chars: usize) -> String {
    let total = text.chars().count();
    text.chars().skip(total.saturating_sub(max_chars)).collect()
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes.get(i) == Some(&b'%')
            && let (Some(&hi), Some(&lo)) = (bytes.get(i + 1), bytes.get(i + 2))
            && let (Some(h), Some(l)) = (hex_val(hi), hex_val(lo))
        {
            out.push((h << 4) | l);
            i += 3;
            continue;
        }
        if let Some(&b) = bytes.get(i) {
            out.push(b);
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

const fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}
