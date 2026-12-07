use std::sync::Arc;

use crate::home::FridayHome;
use crate::settings::Settings;

use super::error::PluginError;
use super::index::TargetPlatform;
use super::manager::PluginManager;
use super::services::DefaultHostServices;
use super::validate::{expected_tool_prefix, validate_safe_segment};

pub async fn plugins_store_selftest(home: &FridayHome, settings: &Arc<Settings>) -> bool {
    let Ok(manager) = PluginManager::new(
        home.clone(),
        Arc::clone(settings),
        Arc::new(DefaultHostServices),
    ) else {
        println!("plugins-store: FAIL could not create PluginManager");
        return false;
    };
    if let Err(err) = manager.refresh_store().await {
        println!("plugins-store: FAIL refresh_store: {err}");
        return false;
    }
    let listings = manager.store();
    if listings.is_empty() {
        println!("plugins-store: FAIL live store returned no listings");
        return false;
    }
    let target = TargetPlatform::current();
    let mut passed = true;
    for listing in &listings {
        let id_ok = validate_safe_segment(&listing.id).is_ok()
            && validate_safe_segment(&listing.version).is_ok();
        let prefix = expected_tool_prefix(&listing.id);
        let tools_ok = listing.tools.iter().all(|t| t.starts_with(&prefix));
        let sha_ok =
            listing.sha256.len() == 64 && listing.sha256.bytes().all(|b| b.is_ascii_hexdigit());
        let download_note = match listing.resolve_download(target) {
            Ok(dl) => format!(
                "download={} (not loaded: live store currently holds Swift Mac binaries)",
                dl.url
            ),
            Err(PluginError::UnsupportedPlatform { target: t, .. }) => {
                format!("no {t} download in live index yet (cleanly refused)")
            }
            Err(err) => {
                passed = false;
                format!("unexpected error: {err}")
            }
        };
        if !id_ok || !tools_ok || !sha_ok {
            passed = false;
        }
        println!(
            "plugins-store: {} v{} id_ok={id_ok} tools_ok={tools_ok} sha_ok={sha_ok} {download_note}",
            listing.id, listing.version
        );
    }
    passed
}
