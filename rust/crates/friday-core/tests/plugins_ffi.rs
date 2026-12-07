use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Arc, OnceLock};
use std::time::Duration;

use friday_core::home::FridayHome;
use friday_core::plugins::{
    DefaultHostServices, ManualClock, PluginManager, TargetPlatform, plugins_selftest, sha256_hex,
};
use friday_core::settings::Settings;
use serde_json::{Value, json};
use tempfile::TempDir;
use url::Url;

type TestResult = Result<(), Box<dyn std::error::Error>>;

static FIXTURES_DIR: OnceLock<Option<PathBuf>> = OnceLock::new();

fn built_fixtures_dir() -> Result<PathBuf, Box<dyn std::error::Error>> {
    if let Ok(dir) = std::env::var("FRIDAY_PLUGIN_FIXTURES")
        && !dir.is_empty()
    {
        return Ok(PathBuf::from(dir));
    }
    FIXTURES_DIR
        .get_or_init(build_fixtures)
        .clone()
        .ok_or_else(|| "could not build the fixture extensions with cargo".into())
}

fn build_fixtures() -> Option<PathBuf> {
    let mut build = Command::new(env!("CARGO"));
    build.args([
        "build",
        "-p",
        "friday-plugin-abi",
        "--examples",
        "--message-format=json",
    ]);
    if !cfg!(debug_assertions) {
        build.arg("--release");
    }
    let output = build
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .stderr(Stdio::inherit())
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    String::from_utf8_lossy(&output.stdout)
        .lines()
        .filter_map(|line| serde_json::from_str::<Value>(line).ok())
        .filter(|message| {
            message.pointer("/target/name").and_then(Value::as_str) == Some("fixture_echo")
        })
        .filter_map(|message| message.get("filenames")?.as_array().cloned())
        .flatten()
        .filter_map(|file| file.as_str().map(PathBuf::from))
        .find(|file| {
            file.extension()
                .is_some_and(|ext| ext == std::env::consts::DLL_EXTENSION)
        })
        .and_then(|file| file.parent().map(Path::to_path_buf))
}

#[tokio::test]
async fn plugins_selftest_passes_end_to_end_with_built_fixtures() -> TestResult {
    let fixtures_dir = built_fixtures_dir()?;
    let echo_name = format!(
        "{}fixture_echo.{}",
        std::env::consts::DLL_PREFIX,
        std::env::consts::DLL_EXTENSION
    );
    assert!(
        fixtures_dir.join(&echo_name).exists(),
        "build fixtures first with `cargo build -p friday-plugin-abi --examples` (expected {})",
        fixtures_dir.join(&echo_name).display()
    );

    let tmp = TempDir::new()?;
    let home = FridayHome::resolve_with(tmp.path().to_str(), None)?;
    let mut overrides = BTreeMap::new();
    overrides.insert(
        "pluginFixturesDir".to_owned(),
        fixtures_dir.to_string_lossy().into_owned(),
    );
    let settings = Settings::load(&home, overrides)?;
    assert!(plugins_selftest(&home, &settings).await);
    Ok(())
}

#[tokio::test]
async fn repeated_ffi_calls_preserve_string_ownership_across_boundary() -> TestResult {
    let fixtures_dir = built_fixtures_dir()?;
    let echo_path = fixtures_dir.join(format!(
        "{}fixture_echo.{}",
        std::env::consts::DLL_PREFIX,
        std::env::consts::DLL_EXTENSION
    ));
    let bytes = fs::read(&echo_path)?;
    let sha = sha256_hex(&bytes);
    let file_url = Url::from_file_path(&echo_path)
        .map_err(|()| "failed to create file URL")?
        .to_string();

    let tmp = TempDir::new()?;
    let home = FridayHome::resolve_with(tmp.path().to_str(), None)?;
    let index_path = tmp.path().join("index.json");
    let target = TargetPlatform::current().key();
    let index = json!({
        "extensions": [{
            "id": "echo",
            "name": "Echo",
            "author": "Friday",
            "summary": "Repeats text.",
            "version": "1.0",
            "url": file_url,
            "sha256": sha,
            "tools": ["echo_say"],
            "instructions": "Use echo_say to repeat text.",
            "tick": true,
            "downloads": { target: { "url": file_url, "sha256": sha } }
        }]
    });
    fs::write(&index_path, serde_json::to_vec(&index)?)?;
    let index_url = Url::from_file_path(&index_path)
        .map_err(|()| "failed to create index URL")?
        .to_string();
    let mut overrides = BTreeMap::new();
    overrides.insert("pluginIndexURL".to_owned(), index_url);
    let settings = Arc::new(Settings::load(&home, overrides)?);
    let clock = Arc::new(ManualClock::new(Duration::ZERO));
    let manager = PluginManager::with_clock_and_target(
        home,
        settings,
        Arc::new(DefaultHostServices),
        clock,
        TargetPlatform::current(),
    )?;
    manager.start();
    manager.refresh_store().await?;
    let listing = manager
        .store()
        .first()
        .cloned()
        .ok_or("store unexpectedly empty")?;
    manager.install(&listing).await?;

    for i in 0..100 {
        let input = format!("message-{i}");
        let reply = manager
            .call_tool("echo_say", &json!({ "text": input }), None)
            .ok_or("echo_say not loaded")?;
        assert_eq!(
            reply.get("said").and_then(Value::as_str),
            Some(format!("MESSAGE-{i}").as_str())
        );
    }

    manager.uninstall("echo")?;
    Ok(())
}
