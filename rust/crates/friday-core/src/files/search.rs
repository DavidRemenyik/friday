use std::fs;
use std::path::Path;
use std::time::{Duration, Instant};

use serde_json::{Value, json};
use walkdir::WalkDir;

use crate::mask::mask_secrets;

use super::path::{canonical_home, is_private_in, is_skipped_dir, resolve_in, slash_string};
use super::{BINARY_SNIFF_BYTES, MAX_FILE_BYTES, error_json};

const SEARCH_NAME_LIMIT: usize = 50;
const SEARCH_TEXT_LIMIT: usize = 100;
const SEARCH_PER_FILE_LIMIT: usize = 5;
const SEARCH_LINE_CHAR_LIMIT: usize = 300;

pub fn search_files(raw: &str, query: &str) -> Value {
    match canonical_home() {
        Ok(home) => search_files_in(&home, raw, query),
        Err(err) => error_json(&err.message),
    }
}

pub fn search_files_in(home: &Path, raw: &str, query: &str) -> Value {
    if query.is_empty() {
        return error_json("Say what to search for.");
    }
    let url = match resolve_in(home, raw) {
        Ok(path) => path,
        Err(err) => return error_json(&err.message),
    };
    let needle = query.to_lowercase();
    let (names, candidates) = collect_candidates(home, &url, &needle);

    let budget = if names.is_empty() {
        Duration::from_secs(15)
    } else {
        Duration::from_secs(3)
    };
    let deadline = Instant::now() + budget;
    let mut matches = Vec::new();
    let mut timed_out = false;

    for (path, rel_str) in candidates {
        if matches.len() >= SEARCH_TEXT_LIMIT {
            break;
        }
        if Instant::now() >= deadline {
            timed_out = true;
            break;
        }
        let Ok(meta) = fs::metadata(&path) else {
            continue;
        };
        if meta.len() > MAX_FILE_BYTES {
            continue;
        }
        let Ok(data) = fs::read(&path) else {
            continue;
        };
        let sniff_len = data.len().min(BINARY_SNIFF_BYTES);
        if data.get(..sniff_len).is_some_and(|s| s.contains(&0)) {
            continue;
        }
        let Ok(text) = String::from_utf8(data) else {
            continue;
        };
        let mut file_hits = 0usize;
        for (idx, line) in text.lines().enumerate() {
            if file_hits >= SEARCH_PER_FILE_LIMIT || matches.len() >= SEARCH_TEXT_LIMIT {
                break;
            }
            if line.to_lowercase().contains(&needle) {
                let row = format!("{rel_str}:{}:{line}", idx.saturating_add(1));
                let clipped: String = row.chars().take(SEARCH_LINE_CHAR_LIMIT).collect();
                matches.push(mask_secrets(&clipped));
                file_hits = file_hits.saturating_add(1);
            }
        }
    }

    let mut result = json!({
        "folder": url.to_string_lossy(),
        "names": names,
        "matches": matches,
    });
    if let Some(obj) = result.as_object_mut() {
        if matches.len() >= SEARCH_TEXT_LIMIT {
            obj.insert(
                "note".to_owned(),
                Value::String(
                    "Stopped at 100 text matches. Search a narrower folder or phrase.".to_owned(),
                ),
            );
        } else if timed_out {
            obj.insert(
                "note".to_owned(),
                Value::String(
                    "Stopped reading file text early, so text matches are incomplete. Search a smaller folder for more."
                        .to_owned(),
                ),
            );
        } else if names.is_empty() && matches.is_empty() {
            obj.insert("note".to_owned(), Value::String("No matches.".to_owned()));
        }
    }
    result
}

fn collect_candidates(
    home: &Path,
    root: &Path,
    needle: &str,
) -> (Vec<String>, Vec<(std::path::PathBuf, String)>) {
    let mut names = Vec::new();
    let mut candidates = Vec::new();
    let mut walker = WalkDir::new(root).min_depth(1).into_iter();
    while let Some(next) = walker.next() {
        let Ok(entry) = next else { continue };
        let path = entry.path();
        let file_name = entry.file_name().to_string_lossy();
        let is_dir = entry.file_type().is_dir();
        if is_dir && (is_skipped_dir(&file_name) || is_private_in(home, path)) {
            walker.skip_current_dir();
            continue;
        }
        if is_private_in(home, path) {
            continue;
        }
        let Ok(rel) = path.strip_prefix(root) else {
            continue;
        };
        let rel_str = slash_string(rel);
        if names.len() < SEARCH_NAME_LIMIT && file_name.to_lowercase().contains(needle) {
            names.push(rel_str.clone());
        }
        if entry.file_type().is_file() {
            candidates.push((path.to_path_buf(), rel_str));
        }
    }
    (names, candidates)
}
