use std::collections::HashSet;
use std::fs;
use std::path::Path;

use rusqlite::Connection;
use serde_json::{Value, json};
use tempfile::TempDir;

use crate::memory::{Memory, MemoryError, MemoryModel, ModelFuture, gemini_json_response};

struct FnModel<F>(F);

impl<F> MemoryModel for FnModel<F>
where
    F: Fn(&str, &Value) -> Value + Send + Sync,
{
    fn generate<'a>(&'a self, model: &'a str, body: Value) -> ModelFuture<'a> {
        let reply = (self.0)(model, &body);
        Box::pin(async move { Ok::<Value, MemoryError>(gemini_json_response(&reply)) })
    }
}

fn prompt_text(body: &Value) -> &str {
    body.pointer("/contents/0/parts/0/text")
        .and_then(Value::as_str)
        .unwrap_or("")
}

fn seed_legacy_fixture(root: &Path) -> bool {
    let files_ok = fs::write(
        root.join("core.md"),
        "- Mac account name: Ada\n- Prefers dark mode",
    )
    .is_ok()
        && fs::write(
            root.join("profile.md"),
            "Ada Lovelace\n- Works on Analytical Engine\n- Prefers dark mode",
        )
        .is_ok();
    if !files_ok {
        return false;
    }
    let Ok(conn) = Connection::open(root.join("memory.sqlite")) else {
        return false;
    };
    let sql = "\
        CREATE TABLE memories(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, created REAL NOT NULL);\
        INSERT INTO memories(kind, text, created) VALUES('fact', 'Ada lives in London.', 1700000000);\
        INSERT INTO memories(kind, text, created) VALUES('procedure', 'Run swift test before bundling.', 1700000100);\
        CREATE TABLE sessions(id INTEGER PRIMARY KEY, ended REAL NOT NULL, summary TEXT NOT NULL);\
        INSERT INTO sessions(ended, summary) VALUES(1700000200, 'Discussed engine gearing.');";
    conn.execute_batch(sql).is_ok()
}

fn verify_migration_and_search(memory: &Memory) -> bool {
    let core = memory.core();
    let migrated_ok = core.contains("Ada Lovelace")
        && core.contains("Mac account name: Ada")
        && core.matches("Prefers dark mode").count() == 1
        && memory.all_notes().len() == 2
        && memory
            .recent_sessions(5)
            .first()
            .is_some_and(|s| s.contains("Discussed engine gearing."));
    if !migrated_ok {
        return false;
    }
    let added = memory.add(
        "person",
        "Charles Babbage collaborates on the Analytical Engine.",
        Some("Charles Babbage"),
        false,
    ) && memory.add(
        "fact",
        "Temporary test noise about clicking Steam.",
        Some("Steam Noise"),
        false,
    );
    if !added {
        return false;
    }
    let hits = memory.search("Babbage engine", 5);
    if !hits.first().is_some_and(|h| h.id.starts_with("people/")) {
        return false;
    }
    let mut seen = HashSet::new();
    let first = memory.passive_recall("Tell me about Charles Babbage", &mut seen, 2, Some(false));
    let second = memory.passive_recall("Tell me about Charles Babbage", &mut seen, 2, Some(false));
    first.contains("<recalled-memory>") && first.contains("Charles Babbage") && second.is_empty()
}

pub async fn selftest() -> bool {
    let Ok(dir) = TempDir::new() else {
        return false;
    };
    let root = dir.path();
    if !seed_legacy_fixture(root) {
        return false;
    }
    let memory = Memory::new(root);
    memory.flush_git();
    if !verify_migration_and_search(&memory) {
        return false;
    }
    let notes = memory.all_notes();
    let (Some(noise_id), Some(london_id), Some(swift_id), Some(charles_id)) = (
        notes
            .iter()
            .find(|n| n.title == "Steam Noise")
            .map(|n| n.id.clone()),
        notes
            .iter()
            .find(|n| n.text.contains("London"))
            .map(|n| n.id.clone()),
        notes
            .iter()
            .find(|n| n.text.contains("swift test"))
            .map(|n| n.id.clone()),
        notes
            .iter()
            .find(|n| n.id.starts_with("people/"))
            .map(|n| n.id.clone()),
    ) else {
        return false;
    };
    if !memory.add(
        "fact",
        "Ada drinks tea while she codes.",
        Some("Drinks tea while coding"),
        true,
    ) || !memory.add(
        "fact",
        "Ada asked about the weather once.",
        Some("Weather question"),
        true,
    ) {
        return false;
    }
    let Some(tea_id) = memory
        .all_notes()
        .into_iter()
        .find(|n| n.text.contains("tea") && n.id.starts_with("inbox/"))
        .map(|n| n.id)
    else {
        return false;
    };
    let model = FnModel(|_model: &str, body: &Value| {
        if !prompt_text(body).contains("Inbox (2)") {
            return json!({});
        }
        json!({
            "core": "- Ada Lovelace\n- Works on Analytical Engine",
            "archive": [{"id": noise_id, "reason": "one-off test remark"}],
            "delete": [],
            "rewrite": [],
            "promote": [{
                "id": tea_id,
                "kind": "preference",
                "title": "Drinks tea while coding",
                "text": "Ada drinks tea while she codes."
            }],
            "links": [
                {"id": charles_id, "links": [london_id, tea_id]},
                {"id": london_id, "links": [swift_id]}
            ]
        })
    });
    let dreamed = memory.dream(&model, true).await;
    memory.flush_git();
    verify_dream_and_links(
        root,
        &memory,
        dreamed,
        &noise_id,
        &charles_id,
        &london_id,
        &swift_id,
    )
}

fn verify_dream_and_links(
    root: &Path,
    memory: &Memory,
    dreamed: bool,
    noise_id: &str,
    charles_id: &str,
    london_id: &str,
    swift_id: &str,
) -> bool {
    let archive = fs::read_to_string(root.join("memory/ARCHIVE.md")).unwrap_or_default();
    let commits = memory.recent_commits(10);
    let after = Memory::new(root).all_notes();
    let dream_ok = dreamed
        && !after.iter().any(|n| n.id == noise_id)
        && archive.contains("Steam Noise")
        && commits.len() >= 3
        && !after.iter().any(|n| n.id.starts_with("inbox/"))
        && after.iter().any(|n| {
            n.id.starts_with("notes/") && n.kind == "preference" && n.text.contains("tea")
        })
        && archive.contains("Weather question")
        && archive.contains("not kept from inbox")
        && after
            .iter()
            .find(|n| n.id == charles_id)
            .is_some_and(|n| n.links == [london_id])
        && after
            .iter()
            .find(|n| n.id == london_id)
            .is_some_and(|n| n.links == [swift_id]);
    if !dream_ok {
        return false;
    }
    let mut plain_seen = HashSet::new();
    let plain = memory.passive_recall_with(
        "Tell me about Charles Babbage",
        &mut plain_seen,
        2,
        false,
        |_| 0,
    );
    let mut surprise_seen = HashSet::new();
    let surprising = memory.passive_recall_with(
        "Tell me about Charles Babbage",
        &mut surprise_seen,
        2,
        true,
        |_| 0,
    );
    plain.contains("[linked")
        && plain.contains("London")
        && !plain.contains("swift test")
        && surprising.contains("[surprise")
        && surprising.contains("swift test")
        && surprising.ends_with("</recalled-memory>")
}

pub async fn dream_selftest(home: &Path) -> bool {
    let memory = Memory::new(home);
    let _seeded = memory.add(
        "preference",
        "The user prefers concise voice interactions on weekdays.",
        Some("Concise voice interactions"),
        false,
    );
    let _cat = memory.add(
        "fact",
        "The user mentioned their cat once while testing the microphone.",
        Some("Mentioned a cat"),
        true,
    );
    let _short = memory.add(
        "preference",
        "The user wants Friday's spoken replies kept under two sentences.",
        Some("Short replies"),
        true,
    );
    let before = memory.all_notes();
    let (Some(existing_id), Some(short_id)) = (
        before
            .iter()
            .find(|n| n.id.starts_with("notes/"))
            .map(|n| n.id.clone()),
        before
            .iter()
            .find(|n| n.id.starts_with("inbox/") && n.text.contains("two sentences"))
            .map(|n| n.id.clone()),
    ) else {
        return false;
    };
    let model = FnModel(|_model: &str, body: &Value| {
        if !prompt_text(body).contains("Inbox (2)") {
            return json!({});
        }
        json!({
            "core": "- Prefers short spoken replies under two sentences",
            "archive": [],
            "delete": [],
            "rewrite": [],
            "promote": [{
                "id": short_id,
                "kind": "preference",
                "title": "Keeps spoken replies under two sentences",
                "text": "The user wants Friday's spoken replies kept under two sentences."
            }],
            "links": [{
                "id": existing_id,
                "links": ["notes/keeps-spoken-replies-under-two-sentences.md"]
            }]
        })
    });
    let dreamed = memory.dream(&model, true).await;
    memory.flush_git();
    let after = memory.all_notes();
    let inbox_left = after.iter().filter(|n| n.id.starts_with("inbox/")).count();
    let linked = after.iter().filter(|n| !n.links.is_empty()).count();
    dreamed && inbox_left == 0 && linked > 0
}
