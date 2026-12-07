use serde_json::{Value, json};

use super::manager::PluginManager;
use super::selftest::FixtureArtifact;

pub(super) async fn run_echo_refusal_checks<F>(
    manager: &PluginManager,
    echo: &FixtureArtifact,
    target: &str,
    publish: &F,
) -> bool
where
    F: Fn(Value) -> bool,
{
    let mut passed = run_checksum_and_instructions_checks(manager, echo, target, publish).await;
    passed &= run_tool_set_and_prefix_checks(manager, echo, target, publish).await;
    passed
}

fn echo_entry(
    echo: &FixtureArtifact,
    target: &str,
    id: &str,
    sha: &str,
    tools: &Value,
    instructions: &str,
) -> Value {
    json!({
        "id": id,
        "name": "Echo",
        "author": "Friday",
        "summary": "Repeats text.",
        "version": "1.0",
        "url": echo.url,
        "sha256": sha,
        "tools": tools,
        "instructions": instructions,
        "tick": true,
        "downloads": { target: { "url": echo.url, "sha256": sha } }
    })
}

async fn run_checksum_and_instructions_checks<F>(
    manager: &PluginManager,
    echo: &FixtureArtifact,
    target: &str,
    publish: &F,
) -> bool
where
    F: Fn(Value) -> bool,
{
    let mut passed = true;
    let mut check = |ok: bool, label: &str| {
        println!("plugins: {} {label}", if ok { "ok" } else { "FAIL" });
        if !ok {
            passed = false;
        }
    };

    if !publish(echo_entry(
        echo,
        target,
        "echo",
        &"0".repeat(64),
        &json!(["echo_say"]),
        "Use echo_say to repeat text.",
    )) {
        return false;
    }
    let _res = manager.refresh_store().await;
    check(
        manager.store().first().is_some_and(|l| l.id == "echo"),
        "store lists the index",
    );
    if let Some(bad) = manager.store().first() {
        let _err = manager.install(bad).await;
    }
    check(
        manager.installed().is_empty()
            && manager
                .problems()
                .get("echo")
                .is_some_and(|m| m.contains("checksum")),
        "wrong checksum refused",
    );

    if !publish(echo_entry(
        echo,
        target,
        "echo",
        &echo.sha256,
        &json!(["echo_say"]),
        "Something else.",
    )) {
        return false;
    }
    let _res = manager.refresh_store().await;
    if let Some(lying) = manager.store().first() {
        let _res = manager.install(lying).await;
    }
    check(
        manager.declarations(true).is_empty()
            && manager
                .problems()
                .get("echo")
                .is_some_and(|m| m.contains("instructions")),
        "instructions mismatch refused",
    );
    let _res = manager.uninstall("echo");
    passed
}

async fn run_tool_set_and_prefix_checks<F>(
    manager: &PluginManager,
    echo: &FixtureArtifact,
    target: &str,
    publish: &F,
) -> bool
where
    F: Fn(Value) -> bool,
{
    let mut passed = true;
    let mut check = |ok: bool, label: &str| {
        println!("plugins: {} {label}", if ok { "ok" } else { "FAIL" });
        if !ok {
            passed = false;
        }
    };

    let cases = [
        (
            "echo",
            json!([]),
            "store listing does not",
            "refusal: declared tool not in listing",
        ),
        (
            "echo",
            json!(["echo_say", "echo_missing"]),
            "does not declare",
            "refusal: listed tool not declared by library",
        ),
        (
            "other-ext",
            json!(["echo_say"]),
            "prefix",
            "refusal: tool without id prefix",
        ),
    ];

    for (id, tools, expected_substr, label) in cases {
        if !publish(echo_entry(
            echo,
            target,
            id,
            &echo.sha256,
            &tools,
            "Use echo_say to repeat text.",
        )) {
            return false;
        }
        let _res = manager.refresh_store().await;
        if let Some(item) = manager.store().first() {
            let _res = manager.install(item).await;
        }
        check(
            manager.declarations(true).is_empty()
                && manager
                    .problems()
                    .get(id)
                    .is_some_and(|m| m.contains(expected_substr)),
            label,
        );
        let _res = manager.uninstall(id);
    }
    passed
}
