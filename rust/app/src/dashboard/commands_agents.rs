use std::path::PathBuf;
use std::sync::Arc;

use friday_core::agent_bridge::default_socket_path;
use tauri::State;

use super::DashboardState;
use super::types_system::{AgentSessionDto, AgentsSnapshot};

pub(crate) fn build_agents_snapshot(dash: &DashboardState) -> AgentsSnapshot {
    let omo_installed = find_on_path("omo").is_some();
    let sessions = dash
        .connected
        .bridge
        .sessions()
        .into_iter()
        .map(|s| AgentSessionDto {
            id: s.session_id,
            agent: s.agent,
            title: s.title,
            cwd: s.cwd,
            surface: s.surface,
            state: s.state,
            pane_id: s.pane_id,
        })
        .collect();
    AgentsSnapshot {
        omo_installed,
        desk_path: dash.settings.agents_path(),
        idle_threshold_seconds: dash.settings.agent_idle_threshold_seconds(),
        socket_path: default_socket_path(&dash.home).display().to_string(),
        sessions,
    }
}

pub(crate) fn find_on_path(bin: &str) -> Option<PathBuf> {
    let paths = std::env::var_os("PATH")?;
    for dir in std::env::split_paths(&paths) {
        let candidate = dir.join(bin);
        if candidate.is_file() {
            return Some(candidate);
        }
        #[cfg(windows)]
        {
            let exe = dir.join(format!("{bin}.exe"));
            if exe.is_file() {
                return Some(exe);
            }
        }
    }
    None
}

#[tauri::command]
pub(crate) fn dashboard_agents_get(dash: State<'_, Arc<DashboardState>>) -> AgentsSnapshot {
    build_agents_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_agents_update(
    dash: State<'_, Arc<DashboardState>>,
    desk_path: Option<String>,
    idle_threshold_seconds: Option<f64>,
) -> Result<AgentsSnapshot, String> {
    if let Some(ref path) = desk_path {
        dash.settings
            .set_agents_path(path)
            .map_err(|e| e.to_string())?;
    }
    if let Some(secs) = idle_threshold_seconds {
        dash.settings
            .set_agent_idle_threshold_seconds(secs)
            .map_err(|e| e.to_string())?;
    }
    Ok(build_agents_snapshot(&dash))
}
