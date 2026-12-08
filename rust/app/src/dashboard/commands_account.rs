use std::sync::Arc;

use friday_core::account::SecretString;
use friday_core::provider::Backend;
use friday_core::services::{DEFAULT_GATEWAY_URL, test_flight_url};
use friday_setup::config::{LIVE_MODEL, MEMORY_MODEL, WORKER_MODEL};
use serde_json::Value;
use tauri::{AppHandle, State};

use crate::signin;

use super::DashboardState;
use super::types_system::{
    AccountSnapshot, BackendOptionDto, ProviderUpdatePayload, SentInviteDto,
};

pub(crate) fn build_account_snapshot(dash: &DashboardState) -> AccountSnapshot {
    let ps = dash.provider.settings();
    let readiness = dash.provider.readiness();
    let acc = dash.account.state();
    let cloud_enabled = dash
        .settings
        .raw_bool("cloudContextEnabled")
        .unwrap_or(false);
    let (invites_loaded, invites_left, sent_invites) = match acc.invites {
        Some(ref inv) => (
            true,
            inv.left,
            inv.sent
                .iter()
                .map(|s| SentInviteDto {
                    email: s.email.clone(),
                    joined: s.joined,
                })
                .collect(),
        ),
        None => (false, None, Vec::new()),
    };
    let backends = Backend::ALL
        .iter()
        .map(|b| BackendOptionDto {
            id: b.id().to_owned(),
            title: b.title().to_owned(),
            key_hint: b.key_hint().to_owned(),
            key_placeholder: b.key_placeholder().to_owned(),
            default_chat_model: b.default_chat_model().to_owned(),
            default_fast_model: b.default_fast_model().to_owned(),
            uses_omo_sign_in: b.uses_omo_sign_in(),
        })
        .collect();
    AccountSnapshot {
        backend: ps.backend.id().to_owned(),
        backends,
        provider_ready: readiness.is_ready,
        provider_subtitle: readiness.status_subtitle,
        gemini_key: ps.gemini_key.expose().to_owned(),
        text_key: ps.text_key.expose().to_owned(),
        base_url: ps.base_url,
        chat_model: ps.chat_model,
        fast_model: ps.fast_model,
        live_model: ps.live_model,
        default_worker_model: WORKER_MODEL.to_owned(),
        default_memory_model: MEMORY_MODEL.to_owned(),
        default_live_model: LIVE_MODEL.to_owned(),
        signed_in: acc.signed_in(),
        waitlisted: acc.waitlisted(),
        email: acc.email.clone(),
        usage_text: acc.usage_text().to_owned(),
        using_custom_gateway: dash.settings.using_custom_gateway(),
        custom_gateway_url: dash.settings.custom_gateway_url(),
        custom_firebase_api_key: dash.settings.custom_firebase_api_key(),
        default_gateway_url: DEFAULT_GATEWAY_URL.to_owned(),
        cloud_enabled,
        cloud_status_text: if cloud_enabled {
            "Encrypted sync enabled.".to_owned()
        } else {
            "Off. Turn on to sync an encrypted copy with your iPhone and agents.".to_owned()
        },
        cloud_failure: None,
        relay_automatic: dash.settings.relay_automatic(),
        test_flight_url: test_flight_url(&dash.settings).map(Into::into),
        invites_loaded,
        invites_left,
        sent_invites,
    }
}

#[tauri::command]
pub(crate) fn dashboard_account_get(dash: State<'_, Arc<DashboardState>>) -> AccountSnapshot {
    build_account_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_account_update_provider(
    dash: State<'_, Arc<DashboardState>>,
    payload: ProviderUpdatePayload,
) -> AccountSnapshot {
    let mut ps = dash.provider.settings();
    if let Some(ref b) = payload.backend
        && let Some(parsed) = Backend::parse(b)
    {
        ps.backend = parsed;
    }
    if let Some(k) = payload.gemini_key {
        ps.gemini_key = SecretString::new(k);
    }
    if let Some(k) = payload.text_key {
        ps.text_key = SecretString::new(k);
    }
    if let Some(u) = payload.base_url {
        ps.base_url = u;
    }
    if let Some(m) = payload.chat_model {
        ps.chat_model = m;
    }
    if let Some(m) = payload.fast_model {
        ps.fast_model = m;
    }
    if let Some(m) = payload.live_model {
        ps.live_model = m;
    }
    dash.provider.set_settings(ps);
    build_account_snapshot(&dash)
}

#[tauri::command]
pub(crate) async fn dashboard_account_test_provider(
    dash: State<'_, Arc<DashboardState>>,
) -> Result<String, String> {
    dash.provider
        .test_connection()
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub(crate) fn dashboard_account_sign_in(app: AppHandle) {
    signin::start_sign_in(&app);
}

#[tauri::command]
pub(crate) fn dashboard_account_sign_out(
    app: AppHandle,
    dash: State<'_, Arc<DashboardState>>,
) -> AccountSnapshot {
    signin::sign_out(&app);
    dash.provider.refresh_readiness();
    build_account_snapshot(&dash)
}

#[tauri::command]
pub(crate) async fn dashboard_account_check_access(
    dash: State<'_, Arc<DashboardState>>,
) -> Result<AccountSnapshot, String> {
    let _status = dash
        .account
        .check_access()
        .await
        .map_err(|e| e.to_string())?;
    dash.provider.refresh_readiness();
    Ok(build_account_snapshot(&dash))
}

#[tauri::command]
pub(crate) fn dashboard_account_save_gateway(
    dash: State<'_, Arc<DashboardState>>,
    gateway_url: String,
    firebase_api_key: String,
) -> Result<AccountSnapshot, String> {
    dash.account
        .set_custom_gateway(&gateway_url, &firebase_api_key)
        .map_err(|e| e.to_string())?;
    dash.provider.refresh_readiness();
    Ok(build_account_snapshot(&dash))
}

#[tauri::command]
pub(crate) async fn dashboard_account_cloud_context(
    dash: State<'_, Arc<DashboardState>>,
    enabled: Option<bool>,
    relay_automatic: Option<bool>,
) -> Result<AccountSnapshot, String> {
    if let Some(v) = relay_automatic {
        dash.settings
            .set_relay_automatic(v)
            .map_err(|e| e.to_string())?;
    }
    if let Some(want) = enabled {
        dash.settings
            .set_value("cloudContextEnabled", Some(Value::Bool(want)))
            .map_err(|e| e.to_string())?;
        if !want {
            let mut guard = dash.cloud.lock().await;
            let _erased = guard.erase().await;
        }
    }
    Ok(build_account_snapshot(&dash))
}

#[tauri::command]
pub(crate) async fn dashboard_account_create_token(
    dash: State<'_, Arc<DashboardState>>,
    name: String,
    write: bool,
) -> Result<String, String> {
    let guard = dash.cloud.lock().await;
    guard
        .create_token(&name, write)
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub(crate) async fn dashboard_account_send_invite(
    dash: State<'_, Arc<DashboardState>>,
    email: String,
) -> Result<AccountSnapshot, String> {
    dash.account
        .send_invite(&email)
        .await
        .map_err(|e| e.to_string())?;
    Ok(build_account_snapshot(&dash))
}
