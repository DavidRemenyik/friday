use std::collections::BTreeMap;
use std::sync::Arc;

use friday_core::plugins::Listing;
use tauri::{AppHandle, State};
use tauri_plugin_opener::OpenerExt;

use super::types::{AddonDto, StoreSnapshot};
use super::{DashboardState, installed_app_version};

pub(crate) fn build_store_snapshot(dash: &DashboardState) -> StoreSnapshot {
    let agents_added = dash.settings.agent_bridge_enabled();
    let addons = vec![AddonDto {
        id: "agents".to_owned(),
        name: "Agent Sessions".to_owned(),
        summary:
            "Your open coding agents by Friday's eyes: their questions, finishes and follow-ups."
                .to_owned(),
        added: agents_added,
    }];
    let store = dash.plugins.store();
    let mut app_versions = BTreeMap::new();
    for listing in &store {
        if let Some(version) = installed_app_version(listing) {
            app_versions.insert(listing.id.clone(), version);
        }
    }
    StoreSnapshot {
        addons,
        installed: dash.plugins.installed(),
        store,
        problems: dash.plugins.problems(),
        store_problem: dash.plugins.store_problem(),
        app_versions,
    }
}

#[tauri::command]
pub(crate) fn dashboard_store_get(dash: State<'_, Arc<DashboardState>>) -> StoreSnapshot {
    build_store_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_store_toggle_addon(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
    added: bool,
) -> Result<StoreSnapshot, String> {
    if id == "agents" {
        dash.settings
            .set_agent_bridge_enabled(added)
            .map_err(|e| e.to_string())?;
    }
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) async fn dashboard_store_refresh(
    dash: State<'_, Arc<DashboardState>>,
) -> Result<StoreSnapshot, String> {
    let _res = dash.plugins.refresh_store().await;
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) async fn dashboard_store_install(
    dash: State<'_, Arc<DashboardState>>,
    listing: Listing,
) -> Result<StoreSnapshot, String> {
    dash.plugins
        .install(&listing)
        .await
        .map_err(|e| e.to_string())?;
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) fn dashboard_store_set_enabled(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
    enabled: bool,
) -> Result<StoreSnapshot, String> {
    dash.plugins
        .set_enabled(&id, enabled)
        .map_err(|e| e.to_string())?;
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) fn dashboard_store_uninstall(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
) -> Result<StoreSnapshot, String> {
    dash.plugins.uninstall(&id).map_err(|e| e.to_string())?;
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) fn dashboard_store_open_app(app: AppHandle, listing: Listing) -> Result<(), String> {
    let app_name = listing
        .app
        .as_deref()
        .ok_or_else(|| "Extension has no desktop app bundle".to_owned())?;
    #[cfg(target_os = "macos")]
    {
        let path = format!("/Applications/{app_name}");
        app.opener()
            .open_path(path, None::<&str>)
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "macos"))]
    {
        if let Some(source) = listing.source.as_deref() {
            return app
                .opener()
                .open_url(source, None::<&str>)
                .map_err(|e| e.to_string());
        }
        Err(format!(
            "Opening {app_name} is not available on this system yet."
        ))
    }
}
