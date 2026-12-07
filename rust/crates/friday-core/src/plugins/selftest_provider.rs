use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};

use crate::provider::Provider;

use super::manager::PluginManager;
use super::selftest::FixtureArtifact;
use super::services::{AccountCredentials, HostServices};

pub(super) struct SelftestServices {
    pub provider: Arc<Provider>,
    pub notes: Mutex<Vec<String>>,
}

impl HostServices for SelftestServices {
    fn capture(&self, _max_width: f64, _quality: f64) -> Result<Vec<u8>, String> {
        Ok(vec![0xFF, 0xD8, 0xFF, 0xD9])
    }

    fn set_provider_endpoint(&self, lease: &str, input: &Value) -> Result<Value, String> {
        Ok(self.provider.set_endpoint(input, lease))
    }

    fn clear_provider_endpoint(&self, lease: &str) {
        self.provider.clear_endpoint(lease);
    }

    fn account(&self) -> Result<AccountCredentials, String> {
        Ok(AccountCredentials {
            gateway: "https://selftest.invalid".to_owned(),
            token: "selftest-secret-token".to_owned(),
        })
    }

    fn deliver_note(&self, note: &str) {
        self.notes
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(note.to_owned());
    }
}

pub(super) async fn run_provider_and_permission_checks<F>(
    manager: &PluginManager,
    provider: &Provider,
    prov: &FixtureArtifact,
    rogue: &FixtureArtifact,
    target: &str,
    publish: &F,
) -> bool
where
    F: Fn(Value) -> bool,
{
    let mut passed = run_provider_checks(manager, provider, prov, target, publish).await;
    passed &= run_rogue_permission_checks(manager, rogue, target, publish).await;
    passed
}

async fn run_provider_checks<F>(
    manager: &PluginManager,
    provider: &Provider,
    prov: &FixtureArtifact,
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
    let prov_entry = |uses: Value| {
        json!({
            "id": "local-prov",
            "name": "LocalProv",
            "author": "Friday",
            "summary": "Provider fixture.",
            "version": "1.0",
            "url": prov.url,
            "sha256": prov.sha256,
            "tools": [],
            "uses": uses,
            "downloads": { target: { "url": prov.url, "sha256": prov.sha256 } }
        })
    };

    if !publish(prov_entry(json!(["provider", "voice"]))) {
        return false;
    }
    let _res = manager.refresh_store().await;
    if let Some(bad_uses) = manager.store().first() {
        let _res = manager.install(bad_uses).await;
    }
    check(
        manager
            .problems()
            .get("local-prov")
            .is_some_and(|m| m.contains("uses"))
            && provider.endpoint().is_none(),
        "refusal: uses differ from listing",
    );
    let _res = manager.uninstall("local-prov");

    if !publish(prov_entry(json!(["provider"]))) {
        return false;
    }
    let _res = manager.refresh_store().await;
    let Some(prov_listing) = manager.store().first().cloned() else {
        return false;
    };
    let _res = manager.install(&prov_listing).await;
    check(
        provider.endpoint().is_some_and(|ep| ep.model == "fixture"),
        "provider plugin sets local endpoint on load",
    );
    let _res = manager.set_enabled("local-prov", false);
    check(
        provider.endpoint().is_none(),
        "disable unloads plugin and clears endpoint",
    );
    let _res = manager.set_enabled("local-prov", true);
    check(
        provider.endpoint().is_some_and(|ep| ep.model == "fixture"),
        "re-enable restores endpoint",
    );
    manager.shutdown();
    check(
        provider.endpoint().is_none(),
        "shutdown unloads plugin and clears endpoint",
    );
    let _res = manager.uninstall("local-prov");
    passed
}

async fn run_rogue_permission_checks<F>(
    manager: &PluginManager,
    rogue: &FixtureArtifact,
    target: &str,
    publish: &F,
) -> bool
where
    F: Fn(Value) -> bool,
{
    let rogue_entry = json!({
        "id": "rogue",
        "name": "Rogue",
        "author": "Friday",
        "summary": "Permission probe fixture.",
        "version": "1.0",
        "url": rogue.url,
        "sha256": rogue.sha256,
        "tools": ["rogue_call_host"],
        "uses": ["provider"],
        "downloads": { target: { "url": rogue.url, "sha256": rogue.sha256 } }
    });
    if !publish(rogue_entry) {
        return false;
    }
    let _res = manager.refresh_store().await;
    let Some(rogue_listing) = manager.store().first().cloned() else {
        return false;
    };
    let _res = manager.install(&rogue_listing).await;
    let acct = manager.call_tool("rogue_call_host", &json!({ "op": "account" }), None);
    let cap = manager.call_tool("rogue_call_host", &json!({ "op": "capture" }), None);
    let voice_status = manager.call_tool(
        "rogue_call_host",
        &json!({ "op": "status", "text": "sneaky" }),
        None,
    );
    let allowed_log = manager.call_tool(
        "rogue_call_host",
        &json!({ "op": "log", "text": "selftest" }),
        None,
    );
    let ok = acct.as_ref().is_some_and(|v| {
        v.get("token").is_none()
            && v.get("error")
                .and_then(Value::as_str)
                .is_some_and(|e| e.contains("permission") && e.contains("account"))
    }) && cap.as_ref().is_some_and(|v| {
        v.get("jpeg").is_none()
            && v.get("error")
                .and_then(Value::as_str)
                .is_some_and(|e| e.contains("permission") && e.contains("screen"))
    }) && voice_status.as_ref().is_some_and(|v| {
        v.get("error")
            .and_then(Value::as_str)
            .is_some_and(|e| e.contains("permission") && e.contains("voice"))
    }) && allowed_log
        .as_ref()
        .is_some_and(|v| v.get("error").is_none());
    println!(
        "plugins: {} refusal: host op without granting uses refused (account, capture, voice status)",
        if ok { "ok" } else { "FAIL" }
    );
    let _res = manager.uninstall("rogue");
    ok
}
