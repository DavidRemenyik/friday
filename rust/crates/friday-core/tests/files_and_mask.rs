use std::error::Error;
use std::fs;

use friday_core::files::{list_files_in, read_file_in, search_files_in};
use friday_core::mask::mask_secrets;
use serde_json::Value;
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn Error>>;

#[test]
fn files_blocks_outside_home_private_folders_and_env_files() -> TestResult {
    let root = TempDir::new()?;
    let home = root.path().join("home");
    let outside = root.path().join("outside.txt");
    fs::create_dir_all(&home)?;
    fs::write(&outside, "secret")?;

    for rel in [
        ".ssh/id_ed25519",
        ".gnupg/secring.gpg",
        ".aws/credentials",
        ".config/gcloud/credentials.db",
        "Library/Keychains/login.keychain-db",
        "AppData/Local/Secrets/token.txt",
        ".local/share/keyrings/login.keyring",
        "project/.env",
        "project/.env.production",
    ] {
        let target = home.join(rel);
        let parent = target.parent().ok_or("missing parent")?;
        fs::create_dir_all(parent)?;
        fs::write(&target, "sensitive")?;
        let target_str = target.to_str().ok_or("non-utf8 path")?;
        let res = read_file_in(&home, target_str, 1);
        assert!(res.get("error").is_some(), "should block {rel}");
    }

    let outside_str = outside.to_str().ok_or("non-utf8 path")?;
    let outside_res = read_file_in(&home, outside_str, 1);
    assert!(outside_res.get("error").is_some());
    Ok(())
}

#[test]
fn files_list_enforces_400_entry_cap_and_depth_3() -> TestResult {
    let dir = TempDir::new()?;
    let home = fs::canonicalize(dir.path())?;
    let sub = home.join("many");
    fs::create_dir_all(sub.join("a/b/c/d"))?;
    fs::write(sub.join("a/b/c/d/too_deep.txt"), "deep")?;
    fs::create_dir_all(sub.join(".git"))?;
    fs::write(sub.join(".git/config"), "git")?;

    for idx in 0..410 {
        fs::write(sub.join(format!("f{idx:03}.txt")), "x")?;
    }

    let sub_str = sub.to_str().ok_or("non-utf8 path")?;
    let res = list_files_in(&home, sub_str);
    let entries = res
        .get("entries")
        .and_then(Value::as_array)
        .ok_or("missing entries")?;
    assert_eq!(entries.len(), 400);
    assert!(res.get("note").is_some());
    assert!(
        !entries
            .iter()
            .any(|v| v.as_str().unwrap_or("").contains(".git"))
    );
    assert!(
        !entries
            .iter()
            .any(|v| v.as_str().unwrap_or("").contains("too_deep.txt"))
    );
    Ok(())
}

#[test]
fn files_read_paginates_rejects_binary_and_masks_secrets() -> TestResult {
    let dir = TempDir::new()?;
    let home = fs::canonicalize(dir.path())?;

    let big_text_path = home.join("long.txt");
    let line = "a".repeat(200);
    let content = (0..100)
        .map(|_| line.as_str())
        .collect::<Vec<_>>()
        .join("\n");
    fs::write(&big_text_path, content)?;

    let big_str = big_text_path.to_str().ok_or("non-utf8 path")?;
    let first = read_file_in(&home, big_str, 1);
    let next_line = first
        .get("next_line")
        .and_then(Value::as_u64)
        .ok_or("missing next_line")?;
    assert!(next_line > 1 && next_line <= 100);

    let bin_path = home.join("bin.dat");
    fs::write(&bin_path, b"hello\0world")?;
    let binary_str = bin_path.to_str().ok_or("non-utf8 path")?;
    assert!(read_file_in(&home, binary_str, 1).get("error").is_some());

    let secret_path = home.join("notes.txt");
    fs::write(&secret_path, "token AKIAABCDEFGHIJKLMNOP\n")?;
    let secret_str = secret_path.to_str().ok_or("non-utf8 path")?;
    let masked = read_file_in(&home, secret_str, 1);
    assert_eq!(
        masked.get("text").and_then(Value::as_str),
        Some("token [redacted]\n")
    );
    Ok(())
}

#[test]
fn files_search_respects_per_file_and_total_limits() -> TestResult {
    let dir = TempDir::new()?;
    let home = fs::canonicalize(dir.path())?;
    let root = home.join("proj");
    fs::create_dir_all(&root)?;

    for file_idx in 0..25 {
        let lines = (0..10)
            .map(|line_idx| format!("needle line {line_idx}"))
            .collect::<Vec<_>>()
            .join("\n");
        fs::write(root.join(format!("f{file_idx:02}.txt")), lines)?;
    }

    let root_str = root.to_str().ok_or("non-utf8 path")?;
    let res = search_files_in(&home, root_str, "needle");
    let matches = res
        .get("matches")
        .and_then(Value::as_array)
        .ok_or("missing matches")?;
    assert_eq!(matches.len(), 100);
    assert!(res.get("note").is_some());
    Ok(())
}

#[test]
fn mask_secrets_redacts_tokens_and_luhn_cards_only() {
    let google = format!("AIza{}", "A".repeat(35));
    let samples = [
        (
            "JWT eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJkdW1teSJ9.fakeSignature",
            "JWT [redacted]",
        ),
        ("AWS AKIAABCDEFGHIJKLMNOP", "AWS [redacted]"),
        (
            "GitHub ghp_abcd1234efgh5678 github_pat_abcd1234efgh5678",
            "GitHub [redacted] [redacted]",
        ),
        ("Slack xoxb-1234567890-sample", "Slack [redacted]"),
        (
            "Key -----BEGIN PRIVATE KEY-----\nfixture\n-----END PRIVATE KEY-----",
            "Key [redacted]",
        ),
        ("Card 4111 1111 1111 1111", "Card [redacted]"),
        ("IBAN GB82 WEST 1234 5698 7654 32", "IBAN [redacted]"),
    ];
    for (before, expected) in samples {
        assert_eq!(mask_secrets(before), expected);
    }
    assert_eq!(
        mask_secrets(&format!("Google {google} ya29.fakeToken123456")),
        "Google [redacted] [redacted]"
    );
    let control = "Not a card: 4111 1111 1111 1112";
    assert_eq!(mask_secrets(control), control);
}
