use std::collections::HashSet;

use serde_json::Value;

use crate::memory::format::render_markdown;
use crate::memory::io::{read_item, resolve_safe_path, write_atomic};
use crate::memory::store::StoreInner;

pub const MAX_NOTE_LINKS: usize = 4;

pub(super) fn apply_links(inner: &mut StoreInner, reply: &Value) -> bool {
    let mut changed = false;
    let live: HashSet<String> = inner
        .load_index()
        .iter()
        .map(|d| d.item.id.clone())
        .filter(|id| !id.starts_with("inbox/"))
        .collect();
    let Some(entries) = reply.get("links").and_then(Value::as_array) else {
        return false;
    };
    for entry in entries {
        let Some(id) = entry.get("id").and_then(Value::as_str) else {
            continue;
        };
        if !live.contains(id) {
            continue;
        }
        let Some(targets) = entry.get("links").and_then(Value::as_array) else {
            continue;
        };
        let Some(path) = resolve_safe_path(&inner.root, id) else {
            continue;
        };
        let Some(item) = read_item(&path, id) else {
            continue;
        };
        let mut next: Vec<String> = Vec::new();
        for target in targets.iter().filter_map(Value::as_str) {
            if target != id
                && live.contains(target)
                && !next.iter().any(|existing| existing == target)
            {
                next.push(target.to_owned());
                if next.len() == MAX_NOTE_LINKS {
                    break;
                }
            }
        }
        if next == item.links {
            continue;
        }
        let md = render_markdown(&item.kind, &item.title, item.updated, &item.text, &next);
        if write_atomic(&path, &md).is_ok() {
            changed = true;
        }
    }
    changed
}
