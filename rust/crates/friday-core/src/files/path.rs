use std::fs;
use std::path::{Component, Path, PathBuf};

use crate::error::FridayError;

pub const BLOCKED_RELATIVE_PATHS: &[&str] = &[
    ".ssh",
    ".gnupg",
    ".aws",
    ".private",
    ".orbit-signing",
    ".netrc",
    ".config/gcloud",
    "Library",
    "AppData",
    ".local/share/keyrings",
    ".local/share/kwalletd",
    ".pki",
    ".password-store",
    ".mozilla",
    ".config/google-chrome",
    ".config/chromium",
    ".config/BraveSoftware",
    ".config/1Password",
    ".config/Bitwarden",
    ".config/keepassxc",
];

const SKIPPED_DIRS: &[&str] = &[
    ".git",
    "node_modules",
    ".build",
    "DerivedData",
    ".venv",
    "__pycache__",
    ".next",
];

pub fn is_private_in(home: &Path, path: &Path) -> bool {
    if let Some(name) = path.file_name().and_then(|n| n.to_str()) {
        let lower = name.to_ascii_lowercase();
        if lower == ".env" || lower.starts_with(".env.") {
            return true;
        }
    }
    let Ok(rel) = path.strip_prefix(home) else {
        return false;
    };
    let rel_norm = slash_string(rel).to_ascii_lowercase();
    BLOCKED_RELATIVE_PATHS.iter().any(|blocked| {
        let b = blocked.to_ascii_lowercase();
        rel_norm == b
            || rel_norm
                .strip_prefix(&b)
                .is_some_and(|rest| rest.starts_with('/'))
    })
}

pub(crate) fn is_skipped_dir(name: &str) -> bool {
    SKIPPED_DIRS.contains(&name)
}

pub(crate) fn canonical_home() -> Result<PathBuf, FridayError> {
    let raw =
        dirs::home_dir().ok_or_else(|| FridayError::new("Could not find user home folder."))?;
    Ok(fs::canonicalize(&raw).unwrap_or(raw))
}

pub(crate) fn resolve_in(home: &Path, raw: &str) -> Result<PathBuf, FridayError> {
    let given = raw.trim();
    let expanded = expand_tilde(home, if given.is_empty() { "~" } else { given });
    let candidate = if expanded.is_absolute() {
        expanded
    } else {
        home.join(expanded)
    };
    let resolved = resolve_with_symlinks(&candidate);
    if resolved != home && !resolved.starts_with(home) {
        return Err(FridayError::new(
            "Friday reads only inside your home folder.",
        ));
    }
    if is_private_in(home, &resolved) {
        return Err(FridayError::new(
            "That holds private keys or settings, so Friday doesn't read it.",
        ));
    }
    Ok(resolved)
}

pub(crate) fn slash_string(path: &Path) -> String {
    path.components()
        .filter_map(|c| match c {
            Component::Normal(part) => Some(part.to_string_lossy().into_owned()),
            Component::Prefix(_)
            | Component::RootDir
            | Component::CurDir
            | Component::ParentDir => None,
        })
        .collect::<Vec<_>>()
        .join("/")
}

pub(crate) fn outside_home_path(home: &Path) -> String {
    home.parent().map_or_else(
        || "/etc/hosts".to_owned(),
        |p| p.join("friday-outside-test").to_string_lossy().into_owned(),
    )
}

fn expand_tilde(home: &Path, input: &str) -> PathBuf {
    if input == "~" {
        return home.to_path_buf();
    }
    if let Some(rest) = input
        .strip_prefix("~/")
        .or_else(|| input.strip_prefix("~\\"))
    {
        return home.join(rest);
    }
    PathBuf::from(input)
}

fn resolve_with_symlinks(path: &Path) -> PathBuf {
    if let Ok(canon) = fs::canonicalize(path) {
        return canon;
    }
    let normalized = normalize_lexical(path);
    let mut tail: Vec<std::ffi::OsString> = Vec::new();
    let mut current = normalized.as_path();
    loop {
        if let Ok(canon) = fs::canonicalize(current) {
            let mut result = canon;
            for part in tail.into_iter().rev() {
                result.push(part);
            }
            return result;
        }
        let Some(name) = current.file_name() else {
            return normalized;
        };
        tail.push(name.to_os_string());
        let Some(parent) = current.parent() else {
            return normalized;
        };
        current = parent;
    }
}

fn normalize_lexical(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for component in path.components() {
        match component {
            Component::Prefix(prefix) => out.push(prefix.as_os_str()),
            Component::RootDir => out.push(component.as_os_str()),
            Component::CurDir => {}
            Component::ParentDir => {
                out.pop();
            }
            Component::Normal(part) => out.push(part),
        }
    }
    out
}
