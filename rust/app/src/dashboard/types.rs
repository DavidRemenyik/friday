use std::collections::BTreeMap;

use friday_core::plugins::{InstalledPlugin, Listing};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct PermissionItem {
    pub(crate) id: String,
    pub(crate) title: String,
    pub(crate) detail: String,
    pub(crate) state: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors the exact TypeScript HomeSnapshot wire contract"
)]
pub(crate) struct HomeSnapshot {
    pub(crate) provider_ready: bool,
    pub(crate) provider_title: String,
    pub(crate) provider_subtitle: String,
    pub(crate) permissions: Vec<PermissionItem>,
    pub(crate) signed_in: bool,
    pub(crate) waitlisted: bool,
    pub(crate) cloud_enabled: bool,
    pub(crate) cloud_status_text: String,
    pub(crate) cloud_failure: Option<String>,
    pub(crate) cloud_synced: bool,
    pub(crate) test_flight_url: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct MemoryItemDto {
    pub(crate) id: String,
    pub(crate) kind: String,
    pub(crate) title: String,
    pub(crate) text: String,
    pub(crate) links: Vec<String>,
    pub(crate) related: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct MemoryCommitDto {
    pub(crate) id: String,
    pub(crate) message: String,
    pub(crate) date: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct MemorySnapshot {
    pub(crate) core: String,
    pub(crate) items: Vec<MemoryItemDto>,
    pub(crate) commits: Vec<MemoryCommitDto>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SummaryEntryDto {
    pub(crate) id: String,
    pub(crate) level: String,
    pub(crate) timestamp: f64,
    pub(crate) text: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct ActivityEntryDto {
    pub(crate) id: i64,
    pub(crate) timestamp: f64,
    pub(crate) app: String,
    pub(crate) title: String,
    pub(crate) preview: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct TimelineSnapshot {
    pub(crate) summaries: Vec<SummaryEntryDto>,
    pub(crate) activities: Vec<ActivityEntryDto>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct ReminderDto {
    pub(crate) id: String,
    pub(crate) text: String,
    pub(crate) at: f64,
    pub(crate) repeat: String,
    pub(crate) every_minutes: Option<i64>,
    pub(crate) prompt: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct ProactiveHistoryDto {
    pub(crate) id: String,
    pub(crate) at: String,
    pub(crate) kind: String,
    pub(crate) text: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct RemindersSnapshot {
    pub(crate) reminders: Vec<ReminderDto>,
    pub(crate) morning_brief: bool,
    pub(crate) morning_time: String,
    pub(crate) evening_wrap: bool,
    pub(crate) evening_time: String,
    pub(crate) nudges: bool,
    pub(crate) history: Vec<ProactiveHistoryDto>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct VoiceSnapshot {
    pub(crate) voice: String,
    pub(crate) voices: Vec<String>,
    pub(crate) speech_engine: String,
    pub(crate) wake_word: bool,
    pub(crate) wake_phrase: String,
    pub(crate) default_wake_phrase: String,
    pub(crate) meeting_notes: bool,
    pub(crate) writer_tap_rules: String,
    pub(crate) writer_edit_rules: String,
    pub(crate) default_writer_tap_rules: String,
    pub(crate) default_writer_edit_rules: String,
    pub(crate) talk_key_label: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct AppearanceSnapshot {
    pub(crate) avatar: String,
    pub(crate) eye_color: String,
    pub(crate) mood: String,
    pub(crate) hide_during_video: bool,
    pub(crate) beside_fields: bool,
    pub(crate) agents_follow_screen: bool,
    pub(crate) glass_style: String,
    pub(crate) glass_clarity: f64,
    pub(crate) appearance: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct AddonDto {
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) summary: String,
    pub(crate) added: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct StoreSnapshot {
    pub(crate) addons: Vec<AddonDto>,
    pub(crate) installed: Vec<InstalledPlugin>,
    pub(crate) store: Vec<Listing>,
    pub(crate) problems: BTreeMap<String, String>,
    pub(crate) store_problem: Option<String>,
    pub(crate) app_versions: BTreeMap<String, String>,
    pub(crate) target_platform: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct VoiceUpdatePayload {
    pub(crate) voice: Option<String>,
    pub(crate) speech_engine: Option<String>,
    pub(crate) wake_word: Option<bool>,
    pub(crate) wake_phrase: Option<String>,
    pub(crate) meeting_notes: Option<bool>,
    pub(crate) writer_tap_rules: Option<String>,
    pub(crate) writer_edit_rules: Option<String>,
    pub(crate) reset_writer_rules: Option<bool>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct AppearanceUpdatePayload {
    pub(crate) avatar: Option<String>,
    pub(crate) eye_color: Option<String>,
    pub(crate) mood: Option<String>,
    pub(crate) hide_during_video: Option<bool>,
    pub(crate) beside_fields: Option<bool>,
    pub(crate) agents_follow_screen: Option<bool>,
    pub(crate) glass_style: Option<String>,
    pub(crate) glass_clarity: Option<f64>,
    pub(crate) appearance: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct RemindersUpdatePayload {
    pub(crate) morning_brief: Option<bool>,
    pub(crate) morning_time: Option<String>,
    pub(crate) evening_wrap: Option<bool>,
    pub(crate) evening_time: Option<String>,
    pub(crate) nudges: Option<bool>,
}
