use std::collections::BTreeMap;
use std::fs;
use std::sync::{Arc, PoisonError};

use friday_core::connections::{ConnectionPhase, ConnectionStatus, McpServer};
use friday_core::github::TokenSource;
use friday_core::skills::{CATALOG, SkillAvailability, SkillsStore};
use serde_json::Value;
use tauri::State;

use super::DashboardState;
use super::types_system::{
    CalendarRowDto, ConnectionsSnapshot, GitHubStatusDto, RegisteredAppDto, SkillItemDto,
};

pub(crate) async fn build_connections_snapshot(dash: &DashboardState) -> ConnectionsSnapshot {
    let preview = dash
        .preview_connections
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone();
    let (servers, statuses) = if let Some(p) = preview {
        (p.servers, p.statuses)
    } else {
        let _reloaded = dash.connected.store.reload();
        let list = dash.connected.store.servers();
        let mut map = BTreeMap::new();
        for server in &list {
            let phase = if server.enabled {
                ConnectionPhase::Connecting
            } else {
                ConnectionPhase::Disabled
            };
            map.insert(
                server.name.clone(),
                ConnectionStatus {
                    phase,
                    reason: None,
                    tool_count: 0,
                },
            );
        }
        (list, map)
    };

    let enabled_skills: Vec<String> = {
        let mut guard = dash.skills.lock().unwrap_or_else(PoisonError::into_inner);
        guard.reload();
        guard.enabled_ids().to_vec()
    };
    let skills = CATALOG
        .iter()
        .map(|skill| {
            let avail = SkillsStore::availability(skill.id);
            let availability = match avail {
                SkillAvailability::Ready => "ready",
                SkillAvailability::NeedsSetup => "needsSetup",
                SkillAvailability::Unavailable => "unavailable",
            };
            SkillItemDto {
                id: skill.id.to_owned(),
                display_name: skill.display_name.to_owned(),
                subtitle: skill.setup_note.unwrap_or("").to_owned(),
                availability: availability.to_owned(),
                enabled: enabled_skills.iter().any(|id| id == skill.id),
            }
        })
        .collect();

    let calendar_rows = dash
        .connected
        .calendar
        .rows()
        .into_iter()
        .map(|row| CalendarRowDto {
            email: row.email,
            domain: row.domain,
        })
        .collect();

    let gh = dash.connected.github.status().await;
    let github = GitHubStatusDto {
        login: gh.login,
        source: gh.source.map(|src| match src {
            TokenSource::Keychain => "keychain".to_owned(),
            TokenSource::Cli => "cli".to_owned(),
        }),
        error: gh.error,
    };

    let (registered_apps, skill_count) = load_mcp_registrations(dash);

    ConnectionsSnapshot {
        servers,
        statuses,
        skills,
        calendar_rows,
        github,
        registered_apps,
        skill_count,
    }
}

fn load_mcp_registrations(dash: &DashboardState) -> (Vec<RegisteredAppDto>, usize) {
    let path = dash.home.join("mcp-registration.json");
    let Ok(bytes) = fs::read(&path) else {
        return (Vec::new(), 0);
    };
    let Ok(Value::Object(root)) = serde_json::from_slice::<Value>(&bytes) else {
        return (Vec::new(), 0);
    };
    let mut apps = Vec::new();
    let mut skill_count = 0usize;
    for records in root.values() {
        let Some(map) = records.as_object() else {
            continue;
        };
        for (name, details) in map {
            if name.ends_with("SKILL.md") {
                skill_count = skill_count.saturating_add(1);
            } else {
                let reg_path = details
                    .get("path")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                apps.push(RegisteredAppDto {
                    name: name.clone(),
                    path: reg_path,
                });
            }
        }
    }
    apps.sort_by(|a, b| a.name.cmp(&b.name));
    (apps, skill_count)
}

#[tauri::command]
pub(crate) async fn dashboard_connections_get(
    dash: State<'_, Arc<DashboardState>>,
) -> Result<ConnectionsSnapshot, String> {
    Ok(build_connections_snapshot(&dash).await)
}

#[tauri::command]
pub(crate) async fn dashboard_connections_add_server(
    dash: State<'_, Arc<DashboardState>>,
    server: McpServer,
) -> Result<ConnectionsSnapshot, String> {
    dash.connected
        .store
        .add(server)
        .map_err(|e| e.to_string())?;
    Ok(build_connections_snapshot(&dash).await)
}

#[tauri::command]
pub(crate) async fn dashboard_connections_toggle_server(
    dash: State<'_, Arc<DashboardState>>,
    name: String,
    enabled: bool,
) -> Result<ConnectionsSnapshot, String> {
    dash.connected
        .store
        .set_enabled(&name, enabled)
        .map_err(|e| e.to_string())?;
    Ok(build_connections_snapshot(&dash).await)
}

#[tauri::command]
pub(crate) async fn dashboard_connections_remove_server(
    dash: State<'_, Arc<DashboardState>>,
    name: String,
) -> Result<ConnectionsSnapshot, String> {
    dash.connected
        .store
        .remove(&name)
        .map_err(|e| e.to_string())?;
    Ok(build_connections_snapshot(&dash).await)
}

#[tauri::command]
pub(crate) async fn dashboard_connections_toggle_skill(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
    enabled: bool,
) -> Result<ConnectionsSnapshot, String> {
    {
        let mut guard = dash.skills.lock().unwrap_or_else(PoisonError::into_inner);
        guard.reload();
        let mut ids: Vec<String> = guard.enabled_ids().to_vec();
        if enabled {
            if !ids.iter().any(|existing| existing == &id) {
                ids.push(id);
            }
        } else {
            ids.retain(|existing| existing != &id);
        }
        let refs: Vec<&str> = ids.iter().map(String::as_str).collect();
        let _saved = guard.set_enabled(&refs);
    }
    Ok(build_connections_snapshot(&dash).await)
}

#[tauri::command]
pub(crate) async fn dashboard_connections_calendar_connect(
    dash: State<'_, Arc<DashboardState>>,
    domain: Option<String>,
) -> Result<Option<String>, String> {
    let reply = dash
        .connected
        .calendar
        .connect(None, domain.as_deref())
        .await;
    Ok(reply
        .get("error")
        .and_then(Value::as_str)
        .map(ToOwned::to_owned))
}

#[tauri::command]
pub(crate) async fn dashboard_connections_calendar_disconnect(
    dash: State<'_, Arc<DashboardState>>,
    email: String,
) -> Result<ConnectionsSnapshot, String> {
    dash.connected.calendar.disconnect(&email).await;
    Ok(build_connections_snapshot(&dash).await)
}

#[tauri::command]
pub(crate) async fn dashboard_connections_github_save(
    dash: State<'_, Arc<DashboardState>>,
    token: String,
) -> Result<Option<String>, String> {
    Ok(dash.connected.github.save(&token).await)
}

#[tauri::command]
pub(crate) async fn dashboard_connections_github_disconnect(
    dash: State<'_, Arc<DashboardState>>,
) -> Result<ConnectionsSnapshot, String> {
    dash.connected.github.disconnect();
    Ok(build_connections_snapshot(&dash).await)
}
