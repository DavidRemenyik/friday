use std::time::Duration;

use friday_core::plugins::{
    Clock, Listing, MIN_TICK_INTERVAL, ManualClock, PluginError, TickTracker, convert_schema,
    expected_tool_prefix, validate_describe,
};
use serde_json::json;

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn sample_listing(id: &str, tools: Vec<&str>) -> Listing {
    Listing {
        id: id.to_owned(),
        name: "Sample".to_owned(),
        author: "Friday".to_owned(),
        summary: "Test listing".to_owned(),
        version: "1.0.0".to_owned(),
        url: "https://example.invalid/sample.dylib".to_owned(),
        sha256: "a".repeat(64),
        tools: tools.into_iter().map(str::to_owned).collect(),
        instructions: Some("Use sample_run.".to_owned()),
        tick: Some(true),
        source: None,
        app: None,
        uses: Some(vec!["model".to_owned()]),
        plugin: None,
        plugin_sha256: None,
        downloads: None,
        plugin_downloads: None,
    }
}

#[test]
fn validate_describe_enforces_exact_tools_prefix_uses_instructions_and_tick() -> TestResult {
    assert_eq!(expected_tool_prefix("my-notes"), "my_notes_");
    let listing = sample_listing("my-notes", vec!["my_notes_search"]);

    let good = json!({
        "tools": [{
            "name": "my_notes_search",
            "description": "Search notes",
            "parameters": {
                "type": "object",
                "properties": { "query": { "type": "string" } },
                "required": ["query"]
            },
            "narrates": true,
            "voice": true
        }],
        "instructions": "Use sample_run.",
        "tick": 30,
        "uses": ["model"]
    });
    let validated = validate_describe(&listing, &good)?;
    assert_eq!(validated.tick_interval, Some(MIN_TICK_INTERVAL));
    assert!(validated.narrated.contains("my_notes_search"));
    assert!(validated.voice_only.contains("my_notes_search"));
    let schema = convert_schema(&json!({
        "type": "object",
        "properties": { "q": { "type": "string", "enum": ["a", "b"] } },
        "required": ["q", "ghost"]
    }));
    assert_eq!(schema.get("type"), Some(&json!("OBJECT")));
    assert_eq!(schema.pointer("/required/0"), Some(&json!("q")));
    assert_eq!(schema.pointer("/required/1"), None);

    let extra_tool = json!({
        "tools": [
            { "name": "my_notes_search" },
            { "name": "my_notes_extra" }
        ],
        "instructions": "Use sample_run.",
        "tick": 60,
        "uses": ["model"]
    });
    assert!(matches!(
        validate_describe(&listing, &extra_tool),
        Err(PluginError::UndeclaredTool { .. })
    ));

    let missing_tool = json!({
        "tools": [],
        "instructions": "Use sample_run.",
        "tick": 60,
        "uses": ["model"]
    });
    assert!(matches!(
        validate_describe(&listing, &missing_tool),
        Err(PluginError::MissingListedTool { .. })
    ));

    let bad_prefix_listing = sample_listing("my-notes", vec!["other_search"]);
    let bad_prefix = json!({
        "tools": [{ "name": "other_search" }],
        "instructions": "Use sample_run.",
        "tick": 60,
        "uses": ["model"]
    });
    assert!(matches!(
        validate_describe(&bad_prefix_listing, &bad_prefix),
        Err(PluginError::InvalidToolPrefix { .. })
    ));

    let bad_uses = json!({
        "tools": [{ "name": "my_notes_search" }],
        "instructions": "Use sample_run.",
        "tick": 60,
        "uses": ["model", "account"]
    });
    assert!(matches!(
        validate_describe(&listing, &bad_uses),
        Err(PluginError::UsesMismatch { .. })
    ));

    let bad_instructions = json!({
        "tools": [{ "name": "my_notes_search" }],
        "instructions": "",
        "tick": 60,
        "uses": ["model"]
    });
    assert!(matches!(
        validate_describe(&listing, &bad_instructions),
        Err(PluginError::InstructionsMismatch { .. })
    ));

    let bad_tick = json!({
        "tools": [{ "name": "my_notes_search" }],
        "instructions": "Use sample_run.",
        "tick": 0,
        "uses": ["model"]
    });
    assert!(matches!(
        validate_describe(&listing, &bad_tick),
        Err(PluginError::TickMismatch { .. })
    ));
    Ok(())
}

#[test]
fn tick_tracker_paces_at_least_sixty_seconds_with_injected_clock() {
    let clock = ManualClock::new(Duration::ZERO);
    let mut clamped = TickTracker::new(5.0);
    assert_eq!(clamped.interval(), Duration::from_secs(60));
    assert!(clamped.is_due(clock.now()));
    clamped.mark_ticked(clock.now());

    clock.advance(Duration::from_secs(59));
    assert!(!clamped.is_due(clock.now()));
    clock.advance(Duration::from_secs(1));
    assert!(clamped.is_due(clock.now()));
    clamped.mark_ticked(clock.now());
    assert!(!clamped.is_due(clock.now()));

    let custom = TickTracker::new(90.0);
    assert_eq!(custom.interval(), Duration::from_secs(90));
}
