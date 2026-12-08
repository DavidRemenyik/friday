use std::collections::HashMap;
use std::sync::Arc;

use friday_core::memory::VertexMemoryModel;
use friday_core::model::Vertex;
use tauri::{AppHandle, State};
use tauri_plugin_opener::OpenerExt;

use super::DashboardState;
use super::types::{MemoryCommitDto, MemoryItemDto, MemorySnapshot};

pub(crate) fn build_memory_snapshot(dash: &DashboardState, query: &str) -> MemorySnapshot {
    let core = dash.memory.core();
    let all = dash.memory.all_notes();
    let titles: HashMap<String, String> = all
        .iter()
        .map(|item| (item.id.clone(), item.title.clone()))
        .collect();
    let items = dash
        .memory
        .search(query, 100)
        .into_iter()
        .map(|item| {
            let related = item
                .links
                .iter()
                .filter_map(|id| titles.get(id).cloned())
                .collect();
            MemoryItemDto {
                id: item.id,
                kind: item.kind,
                title: item.title,
                text: item.text,
                links: item.links,
                related,
            }
        })
        .collect();
    let commits = dash
        .memory
        .recent_commits(8)
        .into_iter()
        .map(|c| MemoryCommitDto {
            id: c.id,
            message: c.message,
            date: c.date,
        })
        .collect();
    MemorySnapshot {
        core,
        items,
        commits,
    }
}

#[tauri::command]
pub(crate) fn dashboard_memory_get(
    dash: State<'_, Arc<DashboardState>>,
    query: Option<String>,
) -> MemorySnapshot {
    build_memory_snapshot(&dash, query.as_deref().unwrap_or(""))
}

#[tauri::command]
pub(crate) fn dashboard_memory_save_core(
    dash: State<'_, Arc<DashboardState>>,
    core: String,
    query: Option<String>,
) -> MemorySnapshot {
    dash.memory.set_core(&core);
    build_memory_snapshot(&dash, query.as_deref().unwrap_or(""))
}

#[tauri::command]
pub(crate) fn dashboard_memory_update(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
    text: String,
    query: Option<String>,
) -> MemorySnapshot {
    let _updated = dash.memory.update(&id, &text, None);
    build_memory_snapshot(&dash, query.as_deref().unwrap_or(""))
}

#[tauri::command]
pub(crate) fn dashboard_memory_delete(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
    query: Option<String>,
) -> MemorySnapshot {
    let _deleted = dash.memory.delete(&id);
    build_memory_snapshot(&dash, query.as_deref().unwrap_or(""))
}

#[tauri::command]
pub(crate) async fn dashboard_memory_dream(
    dash: State<'_, Arc<DashboardState>>,
) -> Result<bool, String> {
    let model = VertexMemoryModel::new(Vertex::new(Arc::clone(&dash.provider)));
    Ok(dash.memory.dream(&model, true).await)
}

#[tauri::command]
pub(crate) fn dashboard_memory_open_folder(
    app: AppHandle,
    dash: State<'_, Arc<DashboardState>>,
) -> Result<(), String> {
    let path = dash.memory.root().to_string_lossy().into_owned();
    app.opener()
        .open_path(path, None::<&str>)
        .map_err(|err| err.to_string())
}
