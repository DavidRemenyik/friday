use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::{Value, json};

use crate::account::{Account, CloudRequest};

use super::selftest_server::RunningContextServer;
use super::{CloudContext, FacePreferences, now_secs};

pub(super) async fn verify_chats_prefs_tasks_and_erase(
    cloud: &mut CloudContext,
    account: &Account,
    server: &RunningContextServer,
    marker: &str,
) -> Result<(), String> {
    let chat_id = "11111111-2222-3333-4444-555555555555";
    let chat_body = serde_json::to_vec(&json!({ "title": marker, "updated": 1, "messages": [] }))
        .map_err(|e| e.to_string())?;
    let _put_chat = account
        .context_request(
            &CloudRequest {
                path: &format!("context/chats/{chat_id}"),
                method: reqwest::Method::PUT,
                body: Some(&chat_body),
                timeout: Duration::from_secs(10),
            },
            false,
        )
        .await
        .map_err(|e| e.to_string())?;
    cloud.reset_sync_state();
    cloud
        .sync()
        .await
        .map_err(|e| format!("fresh sync chat: {e}"))?;
    let chats_bytes = account
        .context_request(
            &CloudRequest::get("context/chats", Duration::from_secs(10)),
            false,
        )
        .await
        .map_err(|e| e.to_string())?;
    let chats_json: Value = serde_json::from_slice(&chats_bytes).map_err(|e| e.to_string())?;
    let kept = chats_json
        .get("chats")
        .and_then(Value::as_array)
        .is_some_and(|arr| {
            arr.iter()
                .any(|c| c.get("id").and_then(Value::as_str) == Some(chat_id))
        });
    if !kept {
        return Err("fresh sync deleted remote chat".to_owned());
    }
    let remote_face = FacePreferences {
        avatar: "glow".to_owned(),
        color: "sky".to_owned(),
        mood: "calm".to_owned(),
        updated: now_secs() + 60.0,
    };
    let face_body = serde_json::to_vec(&remote_face).map_err(|e| e.to_string())?;
    let _put_face = account
        .context_request(
            &CloudRequest {
                path: "context/preferences",
                method: reqwest::Method::PUT,
                body: Some(&face_body),
                timeout: Duration::from_secs(10),
            },
            false,
        )
        .await
        .map_err(|e| e.to_string())?;
    cloud.reset_sync_state();
    cloud
        .sync()
        .await
        .map_err(|e| format!("fresh sync prefs: {e}"))?;
    if cloud.load_preferences() != remote_face {
        return Err("remote face preferences did not apply locally".to_owned());
    }
    let asked = Arc::new(Mutex::new(String::new()));
    let asked_cb = Arc::clone(&asked);
    cloud.set_task_consent(Box::new(move |text| {
        text.clone_into(&mut asked_cb.lock().unwrap_or_else(PoisonError::into_inner));
        false
    }));
    let errand = format!("Open the {marker} report");
    let task_body = serde_json::to_vec(&json!({ "text": errand })).map_err(|e| e.to_string())?;
    let _post_task = account
        .context_request(
            &CloudRequest::post("context/task", Some(&task_body), Duration::from_secs(10)),
            false,
        )
        .await
        .map_err(|e| e.to_string())?;
    server.drop_ram_key();
    cloud
        .sync()
        .await
        .map_err(|e| format!("409 rewrap + task sync: {e}"))?;
    if !asked
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .contains(&errand)
    {
        return Err("remote task did not wait for consent approval".to_owned());
    }
    cloud.erase().await.map_err(|e| format!("erase: {e}"))?;
    if cloud.key_file().exists() || cloud.state_file().exists() {
        return Err("erase left vault.key or cloud-sync.json behind".to_owned());
    }
    Ok(())
}
