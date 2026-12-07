use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::{Value, json};
use url::Url;

use crate::home::FridayHome;
use crate::provider::Provider;
use crate::settings::Settings;

use super::clock::{Clock, ManualClock};
use super::index::{TargetPlatform, sha256_hex};
use super::manager::PluginManager;
use super::selftest_provider::{SelftestServices, run_provider_and_permission_checks};
use super::selftest_refusals::run_echo_refusal_checks;
use super::services::HostServices;
use super::storage::{library_path, read_installed};

pub(super) struct FixtureArtifact {
    pub url: String,
    pub sha256: String,
}

pub async fn plugins_selftest(home: &FridayHome, settings: &Settings) -> bool {
    let Some(dir) = resolve_fixtures_dir(settings) else {
        println!(
            "plugins: FAIL missing fixtures dir; build with `cargo build -p friday-plugin-abi --examples` and pass -pluginFixturesDir <dir>"
        );
        return false;
    };
    let (Some(echo), Some(prov), Some(rogue)) = (
        load_fixture(&dir, "fixture_echo"),
        load_fixture(&dir, "fixture_provider"),
        load_fixture(&dir, "fixture_rogue"),
    ) else {
        return false;
    };
    let work = home.join("plugin-fixture");
    if let Err(err) = fs::create_dir_all(&work) {
        println!("plugins: FAIL create work dir: {err}");
        return false;
    }
    let index_path = work.join("index.json");
    let Ok(index_url) = Url::from_file_path(&index_path) else {
        println!("plugins: FAIL index file URL");
        return false;
    };
    let Ok(provider) = Provider::from_home(home, None) else {
        println!("plugins: FAIL init provider");
        return false;
    };
    let provider = Arc::new(provider);
    let services = Arc::new(SelftestServices {
        provider: Arc::clone(&provider),
        notes: Mutex::new(Vec::new()),
    });
    let mut overrides = BTreeMap::new();
    overrides.insert("pluginIndexURL".to_owned(), index_url.to_string());
    let Ok(local_settings) = Settings::load(home, overrides) else {
        println!("plugins: FAIL load settings");
        return false;
    };
    let clock = Arc::new(ManualClock::new(Duration::ZERO));
    let Ok(manager) = PluginManager::with_clock_and_target(
        home.clone(),
        Arc::new(local_settings),
        Arc::clone(&services) as Arc<dyn HostServices>,
        Arc::clone(&clock) as Arc<dyn Clock>,
        TargetPlatform::current(),
    ) else {
        println!("plugins: FAIL create PluginManager");
        return false;
    };
    manager.start();

    let target = TargetPlatform::current().key();
    let publish = |entry: Value| -> bool {
        let Ok(bytes) = serde_json::to_vec(&json!({ "extensions": [entry] })) else {
            return false;
        };
        fs::write(&index_path, bytes).is_ok()
    };

    let mut passed = run_echo_refusal_checks(&manager, &echo, target, &publish).await;
    passed &= run_echo_lifecycle(home, &manager, &services, &clock, &echo, target, &publish).await;
    passed &=
        run_provider_and_permission_checks(&manager, &provider, &prov, &rogue, target, &publish)
            .await;
    passed
}

async fn run_echo_lifecycle<F>(
    home: &FridayHome,
    manager: &PluginManager,
    services: &SelftestServices,
    clock: &ManualClock,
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
    let good_entry = json!({
        "id": "echo",
        "name": "Echo",
        "author": "Friday",
        "summary": "Repeats text.",
        "version": "1.0",
        "url": echo.url,
        "sha256": echo.sha256,
        "tools": ["echo_say"],
        "instructions": "Use echo_say to repeat text.",
        "tick": true,
        "downloads": { target: { "url": echo.url, "sha256": echo.sha256 } }
    });
    if !publish(good_entry) {
        return false;
    }
    let _res = manager.refresh_store().await;
    let Some(good) = manager.store().first().cloned() else {
        return false;
    };
    let _res = manager.install(&good).await;
    let decls = manager.declarations(true);
    check(
        decls.first().and_then(|d| d.get("name")) == Some(&json!("echo_say")),
        "tool declared",
    );
    check(
        decls.first().and_then(|d| d.pointer("/parameters/type")) == Some(&json!("OBJECT")),
        "schema converted",
    );
    let said = manager.call_tool("echo_say", &json!({ "text": "hi" }), None);
    check(
        said.as_ref().and_then(|v| v.get("said")) == Some(&json!("HI")),
        "tool runs",
    );
    check(
        manager.instruction_block().contains("echo_say"),
        "instructions added",
    );
    let first_tick = manager.tick_due();
    let second_tick = manager.tick_due();
    clock.advance(Duration::from_secs(60));
    let third_tick = manager.tick_due();
    let notes = services
        .notes
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone();
    check(
        first_tick == vec!["Echo ticked"]
            && second_tick.is_empty()
            && third_tick == vec!["Echo ticked"]
            && notes == vec!["Echo ticked", "Echo ticked"],
        "tick note delivered and paced at 60s",
    );
    check(
        read_installed(home)
            .first()
            .is_some_and(|item| item.enabled),
        "install saved",
    );
    let _res = manager.set_enabled("echo", false);
    let off = manager.call_tool("echo_say", &json!({ "text": "hi" }), None);
    check(
        manager.declarations(true).is_empty() && off.is_none(),
        "disable removes tools",
    );
    let echo_lib = library_path(home, &good.id, &good.version).ok();
    let _res = manager.uninstall("echo");
    check(
        read_installed(home).is_empty() && echo_lib.is_some_and(|p| !p.exists()),
        "uninstall removes files",
    );
    passed
}

fn resolve_fixtures_dir(settings: &Settings) -> Option<PathBuf> {
    if let Some(dir) = settings.raw_string("pluginFixturesDir")
        && !dir.is_empty()
    {
        return Some(PathBuf::from(dir));
    }
    if let Ok(dir) = std::env::var("FRIDAY_PLUGIN_FIXTURES")
        && !dir.is_empty()
    {
        return Some(PathBuf::from(dir));
    }
    let exe = std::env::current_exe().ok()?;
    let candidate = exe.parent()?.join("examples");
    candidate.is_dir().then_some(candidate)
}

fn load_fixture(dir: &Path, stem: &str) -> Option<FixtureArtifact> {
    let filename = format!(
        "{}{stem}.{}",
        std::env::consts::DLL_PREFIX,
        std::env::consts::DLL_EXTENSION
    );
    let path = dir.join(&filename);
    let bytes = match fs::read(&path) {
        Ok(b) => b,
        Err(err) => {
            println!("plugins: FAIL fixture missing at {}: {err}", path.display());
            return None;
        }
    };
    let abs_path = std::path::absolute(&path).unwrap_or(path);
    let Ok(url) = Url::from_file_path(&abs_path) else {
        println!("plugins: FAIL fixture URL for {}", abs_path.display());
        return None;
    };
    Some(FixtureArtifact {
        url: url.to_string(),
        sha256: sha256_hex(&bytes),
    })
}
