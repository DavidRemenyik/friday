use std::collections::BTreeMap;

use friday_core::connections::{ConnectionStatus, McpServer};
use serde::{Deserialize, Serialize};

use super::types::PermissionItem;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SkillItemDto {
    pub(crate) id: String,
    pub(crate) display_name: String,
    pub(crate) subtitle: String,
    pub(crate) availability: String,
    pub(crate) enabled: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct CalendarRowDto {
    pub(crate) email: Option<String>,
    pub(crate) domain: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct GitHubStatusDto {
    pub(crate) login: Option<String>,
    pub(crate) source: Option<String>,
    pub(crate) error: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct RegisteredAppDto {
    pub(crate) name: String,
    pub(crate) path: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct ConnectionsSnapshot {
    pub(crate) servers: Vec<McpServer>,
    pub(crate) statuses: BTreeMap<String, ConnectionStatus>,
    pub(crate) skills: Vec<SkillItemDto>,
    pub(crate) calendar_rows: Vec<CalendarRowDto>,
    pub(crate) github: GitHubStatusDto,
    pub(crate) registered_apps: Vec<RegisteredAppDto>,
    pub(crate) skill_count: usize,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct AgentSessionDto {
    pub(crate) id: String,
    pub(crate) agent: String,
    pub(crate) title: String,
    pub(crate) cwd: String,
    pub(crate) surface: String,
    pub(crate) state: String,
    pub(crate) pane_id: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct AgentsSnapshot {
    pub(crate) omo_installed: bool,
    pub(crate) desk_path: String,
    pub(crate) idle_threshold_seconds: f64,
    pub(crate) socket_path: String,
    pub(crate) sessions: Vec<AgentSessionDto>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct PrivacySnapshot {
    pub(crate) platform_label: String,
    pub(crate) permissions: Vec<PermissionItem>,
    pub(crate) capture_paused: bool,
    pub(crate) ignore_list: Vec<String>,
    pub(crate) launch_at_login: bool,
    pub(crate) show_in_dock: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct BackendOptionDto {
    pub(crate) id: String,
    pub(crate) title: String,
    pub(crate) key_hint: String,
    pub(crate) key_placeholder: String,
    pub(crate) default_chat_model: String,
    pub(crate) default_fast_model: String,
    pub(crate) uses_omo_sign_in: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SentInviteDto {
    pub(crate) email: String,
    pub(crate) joined: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors the exact TypeScript AccountSnapshot wire contract"
)]
pub(crate) struct AccountSnapshot {
    pub(crate) backend: String,
    pub(crate) backends: Vec<BackendOptionDto>,
    pub(crate) provider_ready: bool,
    pub(crate) provider_subtitle: String,
    pub(crate) gemini_key: String,
    pub(crate) text_key: String,
    pub(crate) base_url: String,
    pub(crate) chat_model: String,
    pub(crate) fast_model: String,
    pub(crate) live_model: String,
    pub(crate) default_worker_model: String,
    pub(crate) default_memory_model: String,
    pub(crate) default_live_model: String,
    pub(crate) signed_in: bool,
    pub(crate) waitlisted: bool,
    pub(crate) email: Option<String>,
    pub(crate) usage_text: String,
    pub(crate) using_custom_gateway: bool,
    pub(crate) custom_gateway_url: String,
    pub(crate) custom_firebase_api_key: String,
    pub(crate) default_gateway_url: String,
    pub(crate) cloud_enabled: bool,
    pub(crate) cloud_status_text: String,
    pub(crate) cloud_failure: Option<String>,
    pub(crate) relay_automatic: bool,
    pub(crate) test_flight_url: Option<String>,
    pub(crate) invites_loaded: bool,
    pub(crate) invites_left: Option<u64>,
    pub(crate) sent_invites: Vec<SentInviteDto>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct ReleaseUpdateDto {
    pub(crate) version: String,
    pub(crate) build: u64,
    pub(crate) notes: Vec<String>,
    pub(crate) url: String,
    pub(crate) size: u64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct UpdatesSnapshot {
    pub(crate) version: String,
    pub(crate) channel: String,
    pub(crate) short_commit: String,
    pub(crate) last_checked: Option<String>,
    pub(crate) status_message: String,
    pub(crate) error_message: Option<String>,
    pub(crate) has_actionable_update: bool,
    pub(crate) available: Option<ReleaseUpdateDto>,
    pub(crate) github_username: String,
    pub(crate) cla_phrase: String,
    pub(crate) repo_url: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct HelpSnapshot {
    pub(crate) wake_phrase: String,
    pub(crate) talk_key_label: String,
    pub(crate) platform_label: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct ProviderUpdatePayload {
    pub(crate) backend: Option<String>,
    pub(crate) gemini_key: Option<String>,
    pub(crate) text_key: Option<String>,
    pub(crate) base_url: Option<String>,
    pub(crate) chat_model: Option<String>,
    pub(crate) fast_model: Option<String>,
    pub(crate) live_model: Option<String>,
}
