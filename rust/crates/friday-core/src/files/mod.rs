mod path;
mod search;

use std::fs;
use std::path::Path;

use scopeguard::guard;
use serde_json::{Value, json};
use walkdir::WalkDir;

use crate::mask::mask_secrets;

pub use path::{BLOCKED_RELATIVE_PATHS, is_private_in};
pub use search::{search_files, search_files_in};

use path::{canonical_home, is_skipped_dir, outside_home_path, resolve_in, slash_string};

pub(super) const MAX_FILE_BYTES: u64 = 5_000_000;
pub(super) const BINARY_SNIFF_BYTES: usize = 8_000;
const READ_CHAR_LIMIT: usize = 15_000;
const LIST_ENTRY_LIMIT: usize = 400;

pub fn list_files(raw: &str) -> Value {
    match canonical_home() {
        Ok(home) => list_files_in(&home, raw),
        Err(err) => error_json(&err.message),
    }
}

pub fn read_file(raw: &str, from_line: usize) -> Value {
    match canonical_home() {
        Ok(home) => read_file_in(&home, raw, from_line),
        Err(err) => error_json(&err.message),
    }
}

pub fn list_files_in(home: &Path, raw: &str) -> Value {
    let url = match resolve_in(home, raw) {
        Ok(path) => path,
        Err(err) => return error_json(&err.message),
    };
    if !url.is_dir() {
        return error_json(&format!("No folder at {}.", url.display()));
    }

    let mut entries = Vec::new();
    let mut more = false;
    let mut walker = WalkDir::new(&url).min_depth(1).max_depth(3).into_iter();
    while let Some(next) = walker.next() {
        let Ok(entry) = next else { continue };
        let is_dir = entry.file_type().is_dir();
        let file_name = entry.file_name().to_string_lossy();
        let path = entry.path();
        if is_dir && (is_skipped_dir(&file_name) || is_private_in(home, path)) {
            walker.skip_current_dir();
            continue;
        }
        if is_private_in(home, path) {
            continue;
        }
        if entries.len() >= LIST_ENTRY_LIMIT {
            more = true;
            break;
        }
        if let Ok(rel) = path.strip_prefix(&url) {
            let mut label = slash_string(rel);
            if is_dir {
                label.push('/');
            }
            entries.push(label);
        }
    }

    let mut result = json!({
        "folder": url.to_string_lossy(),
        "entries": entries,
    });
    if more && let Some(obj) = result.as_object_mut() {
        obj.insert(
            "note".to_owned(),
            Value::String("Only the first 400 entries. List a subfolder for more.".to_owned()),
        );
    }
    result
}

pub fn read_file_in(home: &Path, raw: &str, from_line: usize) -> Value {
    let url = match resolve_in(home, raw) {
        Ok(path) => path,
        Err(err) => return error_json(&err.message),
    };
    let name = url.file_name().map_or_else(
        || url.to_string_lossy().into_owned(),
        |n| n.to_string_lossy().into_owned(),
    );
    let metadata = match fs::metadata(&url) {
        Ok(meta) => meta,
        Err(err) => return error_json(&err.to_string()),
    };
    if metadata.len() > MAX_FILE_BYTES {
        return error_json(&format!("{name} is too large to read."));
    }
    let data = match fs::read(&url) {
        Ok(bytes) => bytes,
        Err(err) => return error_json(&err.to_string()),
    };
    let sniff_len = data.len().min(BINARY_SNIFF_BYTES);
    let is_binary = data
        .get(..sniff_len)
        .is_some_and(|slice| slice.contains(&0));
    let Ok(text) = String::from_utf8(data) else {
        return error_json(&format!("{name} is not a text file."));
    };
    if is_binary {
        return error_json(&format!("{name} is not a text file."));
    }

    let lines: Vec<&str> = text.split('\n').collect();
    let total = lines.len().max(1);
    let first = from_line.clamp(1, total);
    let mut chunk = Vec::new();
    let mut length = 0usize;
    if let Some(slice) = lines.get(first.saturating_sub(1)..) {
        for &row in slice {
            let row_chars = row.chars().count();
            if !chunk.is_empty() && length.saturating_add(row_chars) > READ_CHAR_LIMIT {
                break;
            }
            chunk.push(row);
            length = length.saturating_add(row_chars).saturating_add(1);
        }
    }
    let last = first.saturating_add(chunk.len()).saturating_sub(1);
    let joined = chunk.join("\n");
    let mut result = json!({
        "file": url.to_string_lossy(),
        "lines": format!("{first}-{last} of {}", lines.len()),
        "text": mask_secrets(&joined),
    });
    if last < lines.len()
        && let Some(obj) = result.as_object_mut()
    {
        obj.insert("next_line".to_owned(), Value::from(last.saturating_add(1)));
    }
    result
}

pub fn selftest() -> bool {
    let Ok(home) = canonical_home() else {
        println!("files: could not resolve user home directory");
        return false;
    };
    let dir = home.join(format!(".friday-files-selftest-{}", std::process::id()));
    let _cleanup = guard(dir.clone(), |path| {
        let _removed = fs::remove_dir_all(path).ok();
    });

    let fixtures = [
        ("README.md", "# Demo\nAlpha line\n"),
        ("docs/guide.md", "Beta needle\n"),
        ("docs/.git/config", "needle\n"),
        (".env", "SECRET=needle\n"),
    ];
    for (name, text) in fixtures {
        let target = dir.join(name);
        if let Some(parent) = target.parent()
            && fs::create_dir_all(parent).is_err()
        {
            return false;
        }
        if fs::write(&target, text).is_err() {
            return false;
        }
    }

    let dir_str = dir.to_string_lossy();
    let listed_val = list_files(&dir_str);
    let entries = string_array(&listed_val, "entries");
    let listed = entries.iter().any(|e| e == "README.md")
        && entries.iter().any(|e| e == "docs/guide.md")
        && !entries.iter().any(|e| e.contains(".git/"));

    let read_val = read_file(&dir.join("README.md").to_string_lossy(), 2);
    let opened = read_val
        .get("text")
        .and_then(Value::as_str)
        .is_some_and(|t| t.starts_with("Alpha line"));

    let search_val = search_files(&dir_str, "NEEDLE");
    let matches = string_array(&search_val, "matches");
    let found = matches == vec!["docs/guide.md:1:Beta needle".to_owned()];

    let env_path = dir.join(".env").to_string_lossy().into_owned();
    let outside = outside_home_path(&home);
    let refused_paths = [
        "~/.ssh/id_ed25519",
        outside.as_str(),
        env_path.as_str(),
        "~/Library/Keychains",
        "~/AppData/Local",
        "~/.local/share/keyrings",
    ];
    let refused = refused_paths
        .iter()
        .all(|candidate| read_file(candidate, 1).get("error").is_some());

    println!(
        "files: listed {listed} {entries:?} read {opened} search {found} {matches:?} refused {refused}"
    );
    listed && opened && found && refused
}

pub(super) fn error_json(message: &str) -> Value {
    json!({ "error": message })
}

fn string_array(value: &Value, key: &str) -> Vec<String> {
    value
        .get(key)
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(Value::as_str)
                .map(str::to_owned)
                .collect()
        })
        .unwrap_or_default()
}
