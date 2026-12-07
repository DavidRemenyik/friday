use std::collections::HashSet;
use std::error::Error;
use std::fs;

use friday_core::memory::format::{parse_frontmatter, render_markdown, slug};
use friday_core::memory::io::read_item;
use friday_core::memory::recall::{IndexedDoc, linked_notes, scored_search};
use friday_core::memory::{Memory, MemoryItem};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn Error>>;

#[test]
fn frontmatter_round_trips_exact_mac_swift_format() -> TestResult {
    let dir = TempDir::new()?;
    let mac_fixture = "---\n\
        kind: preference\n\
        title: Prefers 'plain' answers\n\
        updated: 1700000500\n\
        links: notes/rust-port.md, people/ada-lovelace.md\n\
        ---\n\
        Keep spoken answers under two sentences.";
    let path = dir.path().join("prefers-plain-answers.md");
    fs::write(&path, mac_fixture)?;

    let item = read_item(&path, "notes/prefers-plain-answers.md").ok_or("failed to parse")?;
    assert_eq!(item.kind, "preference");
    assert_eq!(item.title, "Prefers 'plain' answers");
    assert_eq!(item.updated, 1_700_000_500.0);
    assert_eq!(
        item.links,
        vec!["notes/rust-port.md", "people/ada-lovelace.md"]
    );
    assert_eq!(item.text, "Keep spoken answers under two sentences.");

    let rerendered = render_markdown(
        &item.kind,
        "Prefers \"plain\"\nanswers",
        item.updated,
        &item.text,
        &item.links,
    );
    assert_eq!(rerendered, mac_fixture);

    let (meta, body) = parse_frontmatter("---\nupdated: 2026-11-28\n---\nDate format body");
    assert_eq!(meta.get("updated").map(String::as_str), Some("2026-11-28"));
    assert_eq!(body, "Date format body");
    Ok(())
}

#[test]
fn id_generation_handles_diacritics_collisions_and_folders() -> TestResult {
    assert_eq!(slug("Café résumé & naïve notes"), "cafe-resume-naive-notes");
    assert_eq!(
        slug("one two three four five six seven eight"),
        "one-two-three-four-five-six"
    );
    assert_eq!(slug("!!!"), "");

    let dir = TempDir::new()?;
    let memory = Memory::new(dir.path());
    assert!(memory.add("fact", "First coffee fact.", Some("Café notes"), false));
    assert!(memory.add("fact", "Second coffee fact.", Some("Café notes"), false));
    assert!(memory.add(
        "person",
        "Grace Hopper built COBOL.",
        Some("Grace Hopper"),
        false
    ));
    assert!(memory.add("fact", "Inbox guess about tea.", Some("!!!"), true));

    let ids: Vec<String> = memory.all_notes().into_iter().map(|n| n.id).collect();
    assert!(ids.contains(&"notes/cafe-notes.md".to_owned()));
    assert!(ids.contains(&"notes/cafe-notes-2.md".to_owned()));
    assert!(ids.contains(&"people/grace-hopper.md".to_owned()));
    assert!(ids.contains(&"inbox/note.md".to_owned()));
    Ok(())
}

#[test]
fn bm25_ranks_title_boost_idf_and_prefix_matching() {
    let docs = vec![
        IndexedDoc::from_item(MemoryItem {
            id: "notes/body-only.md".to_owned(),
            kind: "fact".to_owned(),
            title: "Daily routine".to_owned(),
            text: "Compiles rust workspaces every morning.".to_owned(),
            updated: 100.0,
            links: Vec::new(),
        }),
        IndexedDoc::from_item(MemoryItem {
            id: "notes/title-hit.md".to_owned(),
            kind: "fact".to_owned(),
            title: "Rust compiler workflow".to_owned(),
            text: "Uses cargo clippy before shipping.".to_owned(),
            updated: 90.0,
            links: Vec::new(),
        }),
        IndexedDoc::from_item(MemoryItem {
            id: "notes/other.md".to_owned(),
            kind: "fact".to_owned(),
            title: "Tea preference".to_owned(),
            text: "Prefers green tea in winter.".to_owned(),
            updated: 200.0,
            links: Vec::new(),
        }),
    ];

    let ranked = scored_search(&docs, "rust", 5);
    assert_eq!(ranked.len(), 2);
    assert_eq!(
        ranked.first().map(|(i, _)| i.id.as_str()),
        Some("notes/title-hit.md")
    );

    let prefix = scored_search(&docs, "compil", 5);
    assert_eq!(prefix.len(), 2);

    let short_no_prefix = scored_search(&docs, "co", 5);
    assert_eq!(short_no_prefix.len(), 0);
}

#[test]
fn link_expansion_caps_at_two_and_swaps_second_for_two_hop_surprise() {
    let item = |id: &str, links: &[&str]| MemoryItem {
        id: id.to_owned(),
        kind: "fact".to_owned(),
        title: id.to_owned(),
        text: format!("Body for {id}"),
        updated: 100.0,
        links: links.iter().map(|s| (*s).to_owned()).collect(),
    };
    let hit = item("notes/a.md", &["notes/b.md", "notes/c.md", "notes/d.md"]);
    let docs = vec![
        IndexedDoc::from_item(hit.clone()),
        IndexedDoc::from_item(item("notes/b.md", &["notes/far1.md", "notes/far2.md"])),
        IndexedDoc::from_item(item("notes/c.md", &[])),
        IndexedDoc::from_item(item("notes/d.md", &[])),
        IndexedDoc::from_item(item("notes/far1.md", &[])),
        IndexedDoc::from_item(item("notes/far2.md", &[])),
    ];

    let empty = HashSet::new();
    let plain = linked_notes(&docs, std::slice::from_ref(&hit), &empty, false, |_| 0);
    let plain_ids: Vec<(&str, &str)> = plain.iter().map(|(i, l)| (i.id.as_str(), *l)).collect();
    assert_eq!(
        plain_ids,
        vec![("notes/b.md", "linked"), ("notes/c.md", "linked")]
    );

    let surprising = linked_notes(&docs, &[hit], &empty, true, |_| 1);
    let surprise_ids: Vec<(&str, &str)> = surprising
        .iter()
        .map(|(i, l)| (i.id.as_str(), *l))
        .collect();
    assert_eq!(
        surprise_ids,
        vec![("notes/b.md", "linked"), ("notes/far2.md", "surprise")]
    );
}
