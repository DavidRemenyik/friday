use std::collections::HashSet;
use std::fmt::Write as _;

use chrono::Local;
use friday_setup::prompts::{self, FridayContext, LanguageConfig};
use serde_json::{Value, json};

use crate::memory::{Memory, current_platform};
use crate::settings::Settings;

use super::types::{Chat, ChatRole, DropProjectContext};

pub(super) fn build_instruction(
    memory: &Memory,
    settings: &Settings,
    drop_project: Option<&DropProjectContext>,
) -> String {
    let core = memory.core();
    let sessions = memory.recent_sessions(6);
    let session_refs: Vec<&str> = sessions.iter().map(String::as_str).collect();
    let procs: Vec<String> = memory
        .procedures(8)
        .into_iter()
        .map(|p| format!("{}: {}", p.title, p.text))
        .collect();
    let proc_refs: Vec<&str> = procs.iter().map(String::as_str).collect();
    let date = Local::now().format("%A, %B %-d, %Y").to_string();
    let lang_code = settings
        .raw_string("friday.language")
        .unwrap_or_else(|| "en".to_owned());
    let ctx = FridayContext {
        platform: current_platform(),
        chat: true,
        language: LanguageConfig {
            app_language_code: &lang_code,
            app_language_name: None,
            spoken_language_name: None,
        },
        core: &core,
        recent_sessions: &session_refs,
        procedures: &proc_refs,
        date: &date,
        screens: "1 display",
        skill_blocks: &[],
    };
    let mut base = prompts::friday(&ctx);
    if let Some(proj) = drop_project {
        let _written = write!(
            base,
            "\n\nProject picked in the chat: {} at {}. Use it as the folder for hand_off_task unless the user names another project.",
            proj.title, proj.path
        );
    }
    base
}

pub(super) fn build_attachments(
    memory: &Memory,
    seen: &mut HashSet<String>,
    latest_user_text: &str,
) -> Vec<Value> {
    let now_str = Local::now().format("%A, %B %-d, %Y at %H:%M").to_string();
    let mut note = format!("[Now: {now_str}]");
    if !latest_user_text.trim().is_empty() {
        let recalled = memory.passive_recall(latest_user_text, seen, 3, None);
        if !recalled.is_empty() {
            note.push('\n');
            note.push_str(&recalled);
        }
    }
    vec![json!({ "text": note })]
}

pub(super) fn format_transcript(chat: &Chat) -> Option<String> {
    let has_reply = chat
        .messages
        .iter()
        .any(|m| m.role == ChatRole::Friday && !m.text.is_empty());
    if !has_reply {
        return None;
    }
    let transcript = chat
        .messages
        .iter()
        .map(|m| {
            let who = match m.role {
                ChatRole::User => "User",
                ChatRole::Friday => "Friday",
            };
            format!("{who}: {}", m.text)
        })
        .collect::<Vec<_>>()
        .join("\n");
    Some(transcript)
}
