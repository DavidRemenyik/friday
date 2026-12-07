use std::fs;
use std::path::PathBuf;

use crate::mask::mask_secrets;
use crate::memory::error::{DreamState, Item};
use crate::memory::format::{
    CORE_LIMIT, clean_text, clean_title, day_string, derive_title, is_valid_kind, render_markdown,
    slug, take_chars,
};
use crate::memory::io::{read_item, write_atomic};
use crate::memory::recall::IndexedDoc;

#[derive(Debug)]
pub(crate) struct StoreInner {
    pub(crate) root: PathBuf,
    pub(crate) notes_dir: PathBuf,
    pub(crate) people_dir: PathBuf,
    pub(crate) sessions_dir: PathBuf,
    pub(crate) inbox_dir: PathBuf,
    pub(crate) core_file: PathBuf,
    pub(crate) archive_file: PathBuf,
    pub(crate) dream_state_file: PathBuf,
    pub(crate) cached_docs: Option<Vec<IndexedDoc>>,
    pub(crate) dreaming: bool,
}

impl StoreInner {
    pub(crate) fn new(root: PathBuf) -> Self {
        Self {
            notes_dir: root.join("notes"),
            people_dir: root.join("people"),
            sessions_dir: root.join("sessions"),
            inbox_dir: root.join("inbox"),
            core_file: root.join("core.md"),
            archive_file: root.join("ARCHIVE.md"),
            dream_state_file: root.join(".dream-state.json"),
            root,
            cached_docs: None,
            dreaming: false,
        }
    }

    pub(crate) fn invalidate_cache(&mut self) {
        self.cached_docs = None;
    }

    pub(crate) fn read_core(&self) -> String {
        fs::read_to_string(&self.core_file).unwrap_or_default()
    }

    pub(crate) fn write_core(&self, raw: &str) -> bool {
        let cleaned = take_chars(&mask_secrets(&raw.replace('\0', "")), CORE_LIMIT);
        if cleaned == self.read_core() {
            return false;
        }
        write_atomic(&self.core_file, &cleaned).is_ok()
    }

    pub(crate) fn write_note(
        &mut self,
        raw_kind: &str,
        raw_title: Option<&str>,
        raw_text: &str,
        timestamp: f64,
        inbox: bool,
    ) -> Option<Item> {
        let cleaned = clean_text(raw_text);
        if cleaned.is_empty() {
            return None;
        }
        let kind = if is_valid_kind(raw_kind) {
            raw_kind
        } else {
            "fact"
        };
        let (folder, dir) = if inbox {
            ("inbox", self.inbox_dir.clone())
        } else if kind == "person" {
            ("people", self.people_dir.clone())
        } else {
            ("notes", self.notes_dir.clone())
        };
        let lowered = cleaned.to_lowercase();
        if self
            .load_index()
            .iter()
            .any(|doc| doc.item.text.to_lowercase() == lowered)
        {
            return None;
        }
        let title = raw_title
            .map(clean_title)
            .filter(|t| !t.is_empty())
            .unwrap_or_else(|| derive_title(&cleaned));
        let raw_slug = slug(&title);
        let base_slug = if raw_slug.is_empty() {
            "note".to_owned()
        } else {
            raw_slug
        };
        let mut chosen_slug = base_slug.clone();
        let mut suffix: u32 = 2;
        while dir.join(format!("{chosen_slug}.md")).exists() {
            chosen_slug = format!("{base_slug}-{suffix}");
            suffix = suffix.saturating_add(1);
        }
        let rel = format!("{folder}/{chosen_slug}.md");
        let path = dir.join(format!("{chosen_slug}.md"));
        let md = render_markdown(kind, &title, timestamp, &cleaned, &[]);
        write_atomic(&path, &md).ok()?;
        Some(Item {
            id: rel,
            kind: kind.to_owned(),
            title,
            text: cleaned,
            updated: timestamp,
            links: Vec::new(),
        })
    }

    pub(crate) fn append_session(&self, summary: &str, timestamp: f64) {
        let cleaned = clean_text(summary);
        if cleaned.is_empty() {
            return;
        }
        let day = day_string(timestamp);
        let file = self.sessions_dir.join(format!("{day}.md"));
        let existing = fs::read_to_string(&file).unwrap_or_else(|_| format!("# Sessions {day}\n"));
        if existing.contains(&cleaned) {
            return;
        }
        let sep = if existing.ends_with('\n') { "" } else { "\n" };
        let next = format!("{existing}{sep}- {cleaned}\n");
        let _written = write_atomic(&file, &next);
    }

    pub(crate) fn load_index(&mut self) -> &[IndexedDoc] {
        if self.cached_docs.is_none() {
            let mut docs = Vec::new();
            for (folder, dir) in [
                ("notes", &self.notes_dir),
                ("people", &self.people_dir),
                ("inbox", &self.inbox_dir),
            ] {
                let Ok(entries) = fs::read_dir(dir) else {
                    continue;
                };
                for entry in entries.flatten() {
                    let path = entry.path();
                    if path.extension().and_then(|e| e.to_str()) != Some("md") {
                        continue;
                    }
                    let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
                        continue;
                    };
                    let rel = format!("{folder}/{name}");
                    if let Some(item) = read_item(&path, &rel) {
                        docs.push(IndexedDoc::from_item(item));
                    }
                }
            }
            self.cached_docs = Some(docs);
        }
        self.cached_docs.as_deref().unwrap_or(&[])
    }

    pub(crate) fn read_dream_state(&self) -> DreamState {
        fs::read_to_string(&self.dream_state_file)
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default()
    }

    pub(crate) fn write_dream_state(&self, state: &DreamState) {
        if let Ok(json_text) = serde_json::to_string(state) {
            let _written = write_atomic(&self.dream_state_file, &json_text);
        }
    }
}
