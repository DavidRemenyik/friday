use std::collections::BTreeMap;
use std::sync::{Arc, PoisonError};
use std::time::Duration;

use friday_core::log::Log;
use serde::Serialize;
use serde_json::{Value, json};
use tauri::{AppHandle, Emitter, Manager, State, WebviewWindow};

use crate::app_state::{AppStateStore, ChatLine};
use crate::bridge;
use crate::chat_bridge::ChatBridge;

const TURN_STREAM_TIMEOUT: Duration = Duration::from_secs(120);

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct StoreSnapshotResponse {
    pub(crate) files: BTreeMap<String, String>,
    pub(crate) active_chat_id: String,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct TurnContextResponse {
    pub(crate) persona: String,
    pub(crate) attachments: Vec<Value>,
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_turn_start(
    window: WebviewWindow,
    chat: State<'_, ChatBridge>,
    turn_id: String,
    model: String,
    body: Value,
) {
    let service = Arc::clone(&chat.service);
    let tid = turn_id.clone();
    let app = window.app_handle().clone();
    let handle = tauri::async_runtime::spawn(async move {
        let mut stream = service.stream_turn(&model, &body, TURN_STREAM_TIMEOUT);
        while let Some(item) = stream.next().await {
            match item {
                Ok(chunk) => {
                    let _sent = window.emit(
                        "chat-turn-event",
                        json!({ "turnId": tid, "kind": "chunk", "data": chunk }),
                    );
                }
                Err(err) => {
                    let _sent = window.emit(
                        "chat-turn-event",
                        json!({ "turnId": tid, "kind": "error", "error": err.to_string() }),
                    );
                    remove_turn(&app, &tid);
                    return;
                }
            }
        }
        let _sent = window.emit("chat-turn-event", json!({ "turnId": tid, "kind": "done" }));
        remove_turn(&app, &tid);
    });
    let mut guard = chat
        .active_turns
        .lock()
        .unwrap_or_else(PoisonError::into_inner);
    if let Some(prev) = guard.insert(turn_id, handle) {
        prev.abort();
    }
}

fn remove_turn(app: &AppHandle, turn_id: &str) {
    if let Some(chat) = app.try_state::<ChatBridge>() {
        chat.active_turns
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .remove(turn_id);
    }
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_turn_cancel(chat: State<'_, ChatBridge>, turn_id: String) {
    if let Some(handle) = chat
        .active_turns
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .remove(&turn_id)
    {
        handle.abort();
    }
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri State extractor is passed by value"
)]
pub(crate) fn chat_tool_declarations(chat: State<'_, ChatBridge>) -> Vec<Value> {
    chat.service.declarations()
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_tool_label(chat: State<'_, ChatBridge>, name: String, args: Value) -> String {
    chat.service.describe_tool(&name, &args)
}

#[tauri::command]
pub(crate) async fn chat_tool_run(
    chat: State<'_, ChatBridge>,
    name: String,
    args: Value,
) -> Result<Value, String> {
    Ok(chat.service.run_tool(&name, args).await)
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_context(
    chat: State<'_, ChatBridge>,
    chat_id: String,
    latest_user_text: String,
) -> TurnContextResponse {
    TurnContextResponse {
        persona: chat.service.instruction(),
        attachments: chat.service.attachments(&chat_id, &latest_user_text),
    }
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri State extractor is passed by value"
)]
pub(crate) fn chat_store_load(chat: State<'_, ChatBridge>) -> StoreSnapshotResponse {
    let (files, active_chat_id) = chat.service.store_snapshot();
    StoreSnapshotResponse {
        files,
        active_chat_id,
    }
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_store_write(
    chat: State<'_, ChatBridge>,
    name: String,
    content: String,
) -> Result<(), String> {
    chat.service
        .store_write(&name, &content)
        .map_err(|err| err.to_string())
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_store_delete(chat: State<'_, ChatBridge>, name: String) -> Result<(), String> {
    chat.service
        .store_delete(&name)
        .map_err(|err| err.to_string())
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_sync_island(
    app: AppHandle,
    lines: Vec<ChatLine>,
    replying: bool,
    streaming: bool,
    action: String,
) {
    if let Some(store) = app.try_state::<AppStateStore>() {
        let next = store.update(|s| {
            s.chat = lines;
            s.chat_replying = replying;
            s.chat_streaming = streaming;
            s.chat_action = action;
        });
        bridge::emit_state(&app, &next);
    }
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_learn(
    chat: State<'_, ChatBridge>,
    user: String,
    assistant: String,
    actions: Vec<String>,
) {
    let service = Arc::clone(&chat.service);
    tauri::async_runtime::spawn(async move {
        service.learn_exchange(&user, &assistant, &actions).await;
    });
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri commands receive owned arguments from IPC deserialization"
)]
pub(crate) fn chat_consolidate(chat: State<'_, ChatBridge>, transcript: String) {
    let service = Arc::clone(&chat.service);
    Log::write("chat: consolidating closed conversation");
    tauri::async_runtime::spawn(async move {
        service.consolidate_transcript(&transcript).await;
    });
}
