use std::collections::HashSet;
use std::fs;
use std::path::PathBuf;

use serde_json::{Value, json};

use crate::memory::Memory;
use crate::memory::error::Item;
use crate::memory::format::item_json;
use crate::memory::recall::{
    default_pick_index, default_surprise, passive_recall_with, scored_search,
};

impl Memory {
    pub fn all_notes(&self) -> Vec<Item> {
        self.with_inner(|inner| {
            let mut items: Vec<Item> = inner.load_index().iter().map(|d| d.item.clone()).collect();
            items.sort_by(|a, b| {
                b.updated
                    .total_cmp(&a.updated)
                    .then_with(|| a.id.cmp(&b.id))
            });
            items
        })
    }

    pub fn recent(&self, limit: usize) -> Vec<Item> {
        self.all_notes().into_iter().take(limit).collect()
    }

    pub fn procedures(&self, limit: usize) -> Vec<Item> {
        self.all_notes()
            .into_iter()
            .filter(|item| item.kind == "procedure")
            .take(limit)
            .collect()
    }

    pub fn recent_sessions(&self, limit: usize) -> Vec<String> {
        if limit == 0 {
            return Vec::new();
        }
        self.with_inner(|inner| {
            let Ok(entries) = fs::read_dir(&inner.sessions_dir) else {
                return Vec::new();
            };
            let mut md_files: Vec<PathBuf> = entries
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.extension().and_then(|e| e.to_str()) == Some("md"))
                .collect();
            md_files.sort_by(|a, b| b.file_name().cmp(&a.file_name()));
            let mut lines = Vec::new();
            for file in md_files {
                let Ok(text) = fs::read_to_string(&file) else {
                    continue;
                };
                let day = file
                    .file_stem()
                    .and_then(|s| s.to_str())
                    .unwrap_or_default();
                let entries: Vec<&str> = text
                    .lines()
                    .map(str::trim)
                    .filter_map(|line| line.strip_prefix("- "))
                    .collect();
                for entry in entries.into_iter().rev() {
                    lines.push(format!("[{day}] {entry}"));
                    if lines.len() >= limit {
                        return lines;
                    }
                }
            }
            lines
        })
    }

    pub fn search(&self, query: &str, limit: usize) -> Vec<Item> {
        let trimmed = query.trim();
        if trimmed.is_empty() || trimmed == "*" {
            return self.recent(limit);
        }
        let docs = self.with_inner(|inner| inner.load_index().to_vec());
        scored_search(&docs, trimmed, limit)
            .into_iter()
            .map(|(item, _)| item)
            .collect()
    }

    pub fn passive_recall<S: std::hash::BuildHasher>(
        &self,
        query: &str,
        excluding: &mut HashSet<String, S>,
        limit: usize,
        surprise: Option<bool>,
    ) -> String {
        self.passive_recall_with(
            query,
            excluding,
            limit,
            surprise.unwrap_or_else(default_surprise),
            default_pick_index,
        )
    }

    pub fn passive_recall_with<F, S: std::hash::BuildHasher>(
        &self,
        query: &str,
        excluding: &mut HashSet<String, S>,
        limit: usize,
        surprise: bool,
        pick_index: F,
    ) -> String
    where
        F: FnOnce(usize) -> usize,
    {
        let docs = self.with_inner(|inner| inner.load_index().to_vec());
        passive_recall_with(&docs, query, excluding, limit, surprise, pick_index)
    }

    pub fn recall(&self, query: &str, scope: &str) -> Value {
        let kind = scope.trim().to_lowercase();
        let trimmed = query.trim();
        let all_limit = if trimmed.is_empty() || trimmed == "*" {
            20
        } else {
            8
        };
        let memory_limit = if trimmed.is_empty() || trimmed == "*" {
            50
        } else {
            10
        };
        match kind.as_str() {
            "memory" => {
                let matches: Vec<Value> = self
                    .search(trimmed, memory_limit)
                    .iter()
                    .map(item_json)
                    .collect();
                json!({ "memories": matches })
            }
            "recent" | "activity" => json!({ "activity": [] }),
            "summary" => json!({ "summaries": [] }),
            _ => {
                let memories: Vec<Value> = self
                    .search(trimmed, all_limit)
                    .iter()
                    .map(item_json)
                    .collect();
                json!({ "memories": memories })
            }
        }
    }
}
