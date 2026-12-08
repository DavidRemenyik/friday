use std::collections::BTreeSet;
use std::sync::PoisonError;
use std::time::{Duration, SystemTime};

use serde_json::{Value, json};

use crate::account::SecretString;
use crate::log::Log;

use super::GoogleCalendar;
use super::types::{ACCOUNTS_KEY, CalendarRow, REFRESH_KEY, csv, scoped};

#[derive(Debug, Clone)]
pub(in crate::calendar) struct PendingGate {
    pub(super) fingerprint: String,
    pub(super) at: SystemTime,
}

#[derive(Clone)]
pub(in crate::calendar) struct CachedAccess {
    pub(super) token: SecretString,
    pub(super) expires: SystemTime,
}

impl GoogleCalendar {
    pub(crate) fn calendar_name(&self, email: &str) -> String {
        if self.accounts().len() > 1 {
            format!(", on your {} calendar", Self::domain(email))
        } else {
            String::new()
        }
    }

    pub(crate) fn gate(
        &self,
        fingerprint: &str,
        ask: &str,
        guests: &[String],
        notify: Option<bool>,
    ) -> Option<Value> {
        let question = if guests.is_empty() {
            ask.to_owned()
        } else {
            let verb = if guests.len() == 1 { "is" } else { "are" };
            format!(
                "{ask} {} {verb} on it: send them an email about it?",
                guests.join(", ")
            )
        };
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(ref pending) = guard.pending
            && pending.fingerprint == fingerprint
            && self.turns.last() > pending.at
        {
            if !guests.is_empty() && notify.is_none() {
                return Some(json!({
                    "error": format!("Not done: the event has guests. Ask: {question} Then call again with notify.")
                }));
            }
            guard.pending = None;
            return None;
        }
        guard.pending = Some(PendingGate {
            fingerprint: fingerprint.to_owned(),
            at: self.clock.now(),
        });
        let notify_note = if guests.is_empty() {
            ""
        } else {
            " plus notify set to their answer about emailing"
        };
        Some(json!({
            "status_note": "Not done yet.",
            "ask": question,
            "next": format!("Say the question, wait for the user's answer, and only if they say yes call again with exactly the same arguments{notify_note}."),
        }))
    }

    pub(crate) fn names(&self, key: &str) -> Vec<String> {
        self.secrets
            .read(key)
            .map(|s| csv(s.expose()))
            .unwrap_or_default()
    }

    pub(crate) fn set_names(&self, key: &str, values: &[String]) {
        let mut seen = BTreeSet::new();
        let mut unique = Vec::new();
        for value in values {
            let lower = value.trim().to_lowercase();
            if !lower.is_empty() && seen.insert(lower.clone()) {
                unique.push(lower);
            }
        }
        self.secrets.write(key, &unique.join(","));
    }

    pub(crate) fn cached_access_token(&self, account: &str) -> Option<SecretString> {
        let guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        let cached = guard.access.get(account)?;
        let threshold = self.clock.now() + Duration::from_secs(60);
        (cached.expires > threshold).then(|| cached.token.clone())
    }

    pub(crate) fn cache_access_token(&self, account: &str, token: SecretString, expires_in: i64) {
        let secs = u64::try_from(expires_in.max(0)).unwrap_or(3000);
        let expires = self.clock.now() + Duration::from_secs(secs);
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard
            .access
            .insert(account.to_owned(), CachedAccess { token, expires });
    }

    pub(crate) fn clear_access_token(&self, account: &str) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.access.remove(account);
    }

    pub fn rows(&self) -> Vec<CalendarRow> {
        self.secrets.reload();
        let signed_in = self.accounts();
        let signed_in_domains: BTreeSet<String> =
            signed_in.iter().map(|a| Self::domain(a)).collect();
        let mut rows: Vec<CalendarRow> = signed_in
            .into_iter()
            .map(|email| {
                let dom = Self::domain(&email);
                CalendarRow {
                    email: Some(email),
                    domain: Some(dom),
                    connected: true,
                }
            })
            .collect();
        for domain in self.client_domains() {
            if !signed_in_domains.contains(&domain) {
                rows.push(CalendarRow {
                    email: None,
                    domain: Some(domain),
                    connected: false,
                });
            }
        }
        rows
    }

    pub async fn disconnect(&self, email: &str) {
        let key = scoped(REFRESH_KEY, email);
        if let Some(refresh) = self.secrets.read(&key)
            && !refresh.expose().is_empty()
        {
            let _revoked = self
                .http
                .post(&self.endpoints.revoke_url)
                .header("Content-Type", "application/x-www-form-urlencoded")
                .body(format!("token={}", refresh.expose()))
                .send()
                .await;
        }
        self.secrets.write(&key, "");
        let remaining: Vec<String> = self
            .names(ACCOUNTS_KEY)
            .into_iter()
            .filter(|a| a != email)
            .collect();
        self.set_names(ACCOUNTS_KEY, &remaining);
        {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard.access.remove(email);
            if guard
                .last_event
                .as_ref()
                .is_some_and(|last| last.account == email)
            {
                guard.last_event = None;
            }
        }
        Log::write(&format!("google-calendar: disconnected {email}"));
    }
}
