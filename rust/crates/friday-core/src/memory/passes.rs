use friday_setup::prompts;
use serde_json::Value;

use crate::log::Log;
use crate::memory::Memory;
use crate::memory::consolidate::apply_consolidation;
use crate::memory::dream::apply_dream;
use crate::memory::error::{DreamState, Item};
use crate::memory::format::{day_string, now_seconds, suffix_chars, take_chars};
use crate::memory::model::{DREAM_INTERVAL_SECS, MemoryModel, call_structured, current_platform};

impl Memory {
    pub async fn learn(
        &self,
        model: &dyn MemoryModel,
        user: &str,
        assistant: &str,
        actions: &[String],
    ) {
        if user
            .chars()
            .count()
            .saturating_add(assistant.chars().count())
            <= 12
        {
            return;
        }
        let known = self
            .recent(40)
            .into_iter()
            .map(|item| format!("- [{}] {}: {}", item.kind, item.title, item.text))
            .collect::<Vec<_>>()
            .join("\n");
        let prompt = format!(
            "Core memory:\n{}\n\nAlready stored:\n{known}\n\nExchange:\nUser: {}\nActions taken: {}\nFriday: {}",
            self.core(),
            take_chars(user, 4000),
            actions.join("; "),
            take_chars(assistant, 4000),
        );
        let instruction = prompts::memory_learn(current_platform());
        match call_structured(model, &instruction, &prompt).await {
            Ok(reply) => {
                if let Some(memories) = reply.get("memories").and_then(Value::as_array) {
                    for entry in memories {
                        let Some(text) = entry.get("text").and_then(Value::as_str) else {
                            continue;
                        };
                        let kind = entry.get("kind").and_then(Value::as_str).unwrap_or("fact");
                        let title = entry.get("title").and_then(Value::as_str);
                        if self.add(kind, text, title, true) {
                            Log::write(&format!("memory: learned {text} (inbox)"));
                        }
                    }
                }
            }
            Err(err) => {
                Log::write(&format!("memory: learning failed: {err}"));
            }
        }
    }

    pub async fn consolidate(&self, model: &dyn MemoryModel, transcript: &str) {
        let trimmed = transcript.trim();
        if trimmed.chars().count() <= 20 {
            return;
        }
        let existing: Vec<Item> = self
            .all_notes()
            .into_iter()
            .filter(|item| item.kind != "meeting")
            .collect();
        let stored = existing
            .iter()
            .take(120)
            .map(|item| format!("{} [{}] {}: {}", item.id, item.kind, item.title, item.text))
            .collect::<Vec<_>>()
            .join("\n");
        let prompt = format!(
            "Core memory:\n{}\n\nStored notes (id [kind] title: text):\n{stored}\n\nConversation transcript:\n{}",
            self.core(),
            suffix_chars(trimmed, 12_000),
        );
        let instruction = prompts::memory_consolidate(current_platform());
        match call_structured(model, &instruction, &prompt).await {
            Ok(reply) => {
                let changed =
                    self.with_inner(|inner| apply_consolidation(inner, &reply, &existing));
                if changed {
                    self.commit("chore(memory): consolidate session");
                }
                Log::write("memory: consolidated session");
            }
            Err(err) => {
                Log::write(&format!("memory: consolidation failed: {err}"));
            }
        }
    }

    pub async fn dream(&self, model: &dyn MemoryModel, force: bool) -> bool {
        let Some((existing, current_core)) = self.acquire_dream_snapshot(force) else {
            return false;
        };
        let _reset_dreaming = scopeguard::guard((), |()| {
            self.with_inner(|inner| {
                inner.dreaming = false;
            });
        });

        let (prompt, inbox_ids) = self.build_dream_prompt(&existing, &current_core);
        let reply = match call_structured(model, prompts::memory_dream(), &prompt).await {
            Ok(reply) => reply,
            Err(err) => {
                Log::write(&format!("memory: dream failed: {err}"));
                return false;
            }
        };

        log_dream_reply(&reply);
        let non_meeting: Vec<Item> = existing
            .into_iter()
            .filter(|i| i.kind != "meeting")
            .collect();
        let changed = self.with_inner(|inner| {
            let changed = apply_dream(inner, &reply, &non_meeting, &inbox_ids);
            inner.write_dream_state(&DreamState {
                last_dream_at: now_seconds(),
            });
            changed
        });
        if changed {
            self.commit("chore(dream): consolidate and shrink memory");
            Log::write("memory: dream pass consolidated and shrank memory");
        }
        changed
    }

    fn acquire_dream_snapshot(&self, force: bool) -> Option<(Vec<Item>, String)> {
        self.with_inner(|inner| {
            if inner.dreaming {
                return None;
            }
            let state = inner.read_dream_state();
            let now = now_seconds();
            let existing: Vec<Item> = inner.load_index().iter().map(|d| d.item.clone()).collect();
            let current_core = inner.read_core();
            if !force {
                let due = now - state.last_dream_at >= DREAM_INTERVAL_SECS;
                let needs_work = existing.len() >= 6
                    || current_core.chars().count() > 1400
                    || existing.iter().any(|item| item.id.starts_with("inbox/"));
                if !(due && needs_work) {
                    return None;
                }
            }
            inner.dreaming = true;
            Some((existing, current_core))
        })
    }

    fn build_dream_prompt(&self, existing: &[Item], current_core: &str) -> (String, Vec<String>) {
        let format_line = |item: &Item| {
            let link_suffix = if item.links.is_empty() {
                String::new()
            } else {
                format!(" -> links: {}", item.links.join(", "))
            };
            format!(
                "{} [{}] ({}): {}{link_suffix}",
                item.id, item.kind, item.title, item.text
            )
        };
        let notes: Vec<&Item> = existing
            .iter()
            .filter(|i| !i.id.starts_with("inbox/") && i.kind != "meeting")
            .collect();
        let inbox: Vec<&Item> = existing
            .iter()
            .filter(|i| i.id.starts_with("inbox/"))
            .take(60)
            .collect();
        let notes_text = notes
            .iter()
            .take(200)
            .map(|i| format_line(i))
            .collect::<Vec<_>>()
            .join("\n");
        let inbox_text = inbox
            .iter()
            .map(|i| format_line(i))
            .collect::<Vec<_>>()
            .join("\n");
        let sessions_text = self.recent_sessions(10).join("\n");
        let prompt = format!(
            "Today: {}\nCore memory ({} chars, target <= 1500):\n{current_core}\n\nNotes ({}):\n{notes_text}\n\nInbox ({}):\n{inbox_text}\n\nRecent sessions:\n{sessions_text}",
            day_string(now_seconds()),
            current_core.chars().count(),
            notes.len(),
            inbox.len(),
        );
        let inbox_ids = inbox.into_iter().map(|i| i.id.clone()).collect();
        (prompt, inbox_ids)
    }
}

fn log_dream_reply(reply: &Value) {
    let counts = ["archive", "delete", "rewrite", "promote", "links"]
        .iter()
        .map(|key| {
            let len = reply
                .get(*key)
                .and_then(Value::as_array)
                .map_or(0, Vec::len);
            format!("{key} {len}")
        })
        .collect::<Vec<_>>()
        .join(", ");
    Log::write(&format!("memory: dream reply: {counts}"));
}
