use std::fmt::Write as _;
use std::sync::atomic::Ordering;
use std::sync::{Arc, PoisonError};
use std::time::Duration;

use friday_setup::{config, prompts};

use crate::chronicle::activity_summary;
use crate::log::Log;

use super::ProactiveService;
use super::store::resurface_note;
use super::time::{format_local, next_date, yesterday_string};

const BRIEF_MAX_WORDS: usize = 90;

impl ProactiveService {
    pub async fn check(&self, now: f64) {
        if self
            .deliver
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .is_none()
        {
            return;
        }
        if self
            .checking
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return;
        }
        let _clear = scopeguard::guard(Arc::clone(&self.checking), |flag| {
            flag.store(false, Ordering::Release);
        });
        self.reload();
        let day = format_local(now, "%Y-%m-%d");
        self.process_reminders(now, &day).await;
        self.process_briefs(now, &day).await;
    }

    async fn process_reminders(&self, now: f64, day: &str) {
        for reminder in self.reminders() {
            if reminder.at > now {
                continue;
            }
            let kind = if reminder.prompt {
                "prompt"
            } else {
                "reminder"
            };
            let text = if reminder.prompt {
                let summary = activity_summary(&self.home, day).to_string();
                let prompt = format!(
                    "Request: {}\nToday's activity (JSON): {summary}",
                    reminder.text
                );
                let Some(message) = self
                    .generate_message(prompts::SCHEDULED_REQUEST, &prompt)
                    .await
                else {
                    continue;
                };
                message
            } else {
                format!("Reminder: {}", reminder.text)
            };
            let mut next = self.snapshot_store();
            let Some(idx) = next.reminders.iter().position(|r| r.id == reminder.id) else {
                continue;
            };
            if let Some(next_at) = next_date(&reminder, now) {
                if let Some(slot) = next.reminders.get_mut(idx) {
                    slot.at = next_at;
                }
            } else {
                next.reminders.remove(idx);
            }
            let _recorded = self.record(&text, kind, now, next);
        }
    }

    async fn process_briefs(&self, now: f64, day: &str) {
        let time = format_local(now, "%H:%M");
        for kind in ["morning", "evening"] {
            let morning = kind == "morning";
            if !self.brief_due(kind, morning, day, &time) {
                continue;
            }
            let period = if morning {
                yesterday_string(now).unwrap_or_else(|| day.to_owned())
            } else {
                day.to_owned()
            };
            let summary = activity_summary(&self.home, &period).to_string();
            let mut context = format!("Activity for {period} (JSON): {summary}");
            if morning
                && let Some(memory) = self
                    .memory
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .clone()
                && let Some(item) = resurface_note(&memory, &summary, now)
            {
                let _written = write!(context, "\nSaved item: {}: {}", item.title, item.text);
            }
            let instruction = prompts::brief(morning);
            let Some(message) = self.generate_message(&instruction, &context).await else {
                continue;
            };
            if !self.brief_due(kind, morning, day, &time) {
                continue;
            }
            let text = clip_words(&message, BRIEF_MAX_WORDS);
            let mut next = self.snapshot_store();
            next.last_brief.insert(kind.to_owned(), day.to_owned());
            let _recorded = self.record(&text, kind, now, next);
        }
    }

    fn brief_due(&self, kind: &str, morning: bool, day: &str, time: &str) -> bool {
        let guard = self.store.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.last_brief.get(kind).map(String::as_str) == Some(day) {
            return false;
        }
        if morning {
            guard.settings.morning_brief
                && time >= guard.settings.morning_time.as_str()
                && time < "12:00"
        } else {
            guard.settings.evening_wrap && time >= guard.settings.evening_time.as_str()
        }
    }

    async fn generate_message(&self, instruction: &str, prompt: &str) -> Option<String> {
        let model = self
            .model
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()?;
        if let Ok(reply) = model
            .structured(
                config::MEMORY_MODEL,
                instruction,
                prompt,
                Duration::from_secs(120),
            )
            .await
        {
            reply
                .get("message")
                .and_then(serde_json::Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_owned)
        } else {
            Log::write("proactive: message generation failed");
            None
        }
    }
}

fn clip_words(message: &str, limit: usize) -> String {
    let words: Vec<&str> = message.split_whitespace().collect();
    if words.len() <= limit {
        message.to_owned()
    } else {
        words
            .get(..limit)
            .map_or_else(|| message.to_owned(), |slice| slice.join(" "))
    }
}
