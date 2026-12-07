mod consolidate;
mod dream;
pub mod error;
pub mod format;
pub mod git;
pub mod io;
mod links;
mod migrate;
pub mod model;
mod passes;
mod query;
pub mod recall;
pub mod selftest;
mod store;
pub mod vertex_model;

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use crate::log::Log;
use crate::memory::error::Commit;
use crate::memory::format::{clean_text, clean_title, now_seconds, render_markdown, take_chars};
use crate::memory::io::{read_item, resolve_safe_path, write_atomic};
use crate::memory::store::StoreInner;

pub use error::{Commit as MemoryCommit, Item as MemoryItem, MemoryError};
pub use links::MAX_NOTE_LINKS;
pub use model::{
    DREAM_INTERVAL_SECS, MemoryModel, ModelFuture, current_platform, extract_json,
    extract_structured_reply, gemini_json_response, gemini_structured_request,
};
pub use selftest::{dream_selftest, selftest};
pub use vertex_model::VertexMemoryModel;

#[derive(Debug)]
pub struct Memory {
    root: PathBuf,
    inner: Mutex<StoreInner>,
    git_lock: Mutex<()>,
}

impl Memory {
    pub fn new(home: &Path) -> Self {
        let root = home.join("memory");
        let memory = Self {
            inner: Mutex::new(StoreInner::new(root.clone())),
            root,
            git_lock: Mutex::new(()),
        };
        memory.bootstrap(home);
        memory
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    fn bootstrap(&self, home: &Path) {
        let commit_msg = self.with_inner(|inner| {
            for dir in [
                &inner.root,
                &inner.notes_dir,
                &inner.people_dir,
                &inner.sessions_dir,
                &inner.inbox_dir,
            ] {
                let _created = fs::create_dir_all(dir);
            }
            let gitignore = inner.root.join(".gitignore");
            if !gitignore.exists() {
                let _written = write_atomic(&gitignore, ".dream-state.json\n");
            }
            let fresh_repo = git::init_repo(&inner.root).unwrap_or(false);
            if !inner.core_file.exists() {
                let legacy = migrate::read_legacy(home, &inner.core_file);
                let mut migrated = legacy.migrated;
                for note in legacy.notes {
                    if inner
                        .write_note(&note.kind, None, &note.text, note.created, false)
                        .is_some()
                    {
                        migrated = true;
                    }
                }
                for (ended, summary) in legacy.sessions {
                    inner.append_session(&summary, ended);
                    migrated = true;
                }
                inner.invalidate_cache();
                if !inner.core_file.exists() {
                    let _written = write_atomic(&inner.core_file, "");
                }
                Some(if migrated {
                    "chore(memory): migrate legacy memory store"
                } else {
                    "chore(memory): initialize memory repo"
                })
            } else if fresh_repo {
                Some("chore(memory): initialize memory repo")
            } else {
                None
            }
        });
        if let Some(msg) = commit_msg {
            self.commit(msg);
        }
    }

    pub(crate) fn with_inner<R>(&self, f: impl FnOnce(&mut StoreInner) -> R) -> R {
        let mut guard = self
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        f(&mut guard)
    }

    pub(crate) fn commit(&self, message: &str) {
        let _guard = self
            .git_lock
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Err(err) = git::commit_all(&self.root, message) {
            Log::write(&format!("memory: git commit failed: {err}"));
        }
    }

    pub fn flush_git(&self) {
        let _guard = self
            .git_lock
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
    }

    pub fn core(&self) -> String {
        self.with_inner(|inner| inner.read_core())
    }

    pub fn set_core(&self, value: &str) {
        if self.with_inner(|inner| inner.write_core(value)) {
            self.commit("chore(memory): update core.md");
        }
    }

    pub fn add(&self, kind: &str, text: &str, title: Option<&str>, inbox: bool) -> bool {
        let normalized_kind = kind.trim().to_lowercase();
        if normalized_kind == "core" {
            let cleaned = clean_text(text);
            if cleaned.is_empty() {
                return false;
            }
            let existing = self.core();
            let trimmed = existing.trim();
            if trimmed.to_lowercase().contains(&cleaned.to_lowercase()) {
                return false;
            }
            let next = if trimmed.is_empty() {
                format!("- {cleaned}")
            } else {
                format!("{trimmed}\n- {cleaned}")
            };
            self.set_core(&next);
            return true;
        }
        let saved = self.with_inner(|inner| {
            let item = inner.write_note(&normalized_kind, title, text, now_seconds(), inbox);
            if item.is_some() {
                inner.invalidate_cache();
            }
            item
        });
        let Some(item) = saved else {
            return false;
        };
        let short_title = take_chars(&item.title, 60);
        self.commit(&format!("feat(memory): remember {short_title}"));
        true
    }

    pub fn update(&self, id: &str, text: &str, title: Option<&str>) -> bool {
        let cleaned = clean_text(text);
        if cleaned.is_empty() {
            return false;
        }
        let ok = self.with_inner(|inner| {
            let Some(path) = resolve_safe_path(&inner.root, id) else {
                return false;
            };
            let Some(existing) = read_item(&path, id) else {
                return false;
            };
            let next_title = title
                .map(clean_title)
                .filter(|t| !t.is_empty())
                .unwrap_or(existing.title);
            let md = render_markdown(
                &existing.kind,
                &next_title,
                now_seconds(),
                &cleaned,
                &existing.links,
            );
            let written = write_atomic(&path, &md).is_ok();
            if written {
                inner.invalidate_cache();
            }
            written
        });
        if ok {
            self.commit(&format!("chore(memory): update {id}"));
        }
        ok
    }

    pub fn delete(&self, id: &str) -> bool {
        let ok = self.with_inner(|inner| {
            let Some(path) = resolve_safe_path(&inner.root, id) else {
                return false;
            };
            if !path.exists() {
                return false;
            }
            let removed = fs::remove_file(&path).is_ok();
            if removed {
                inner.invalidate_cache();
            }
            removed
        });
        if ok {
            self.commit(&format!("chore(memory): delete {id}"));
        }
        ok
    }

    pub fn recent_commits(&self, limit: usize) -> Vec<Commit> {
        let _guard = self
            .git_lock
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        git::recent_commits(&self.root, limit)
    }
}
