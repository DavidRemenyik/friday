use std::path::PathBuf;

use super::types::{PromptOption, PromptQuestion};
use super::*;

fn populated_sample() -> AppState {
    AppState {
        phase: AgentPhase::Acting,
        mic_level: 0.42,
        out_level: 0.78,
        caption: "Checking build logs".to_owned(),
        action_text: "Running tests".to_owned(),
        error_text: "Lost connection".to_owned(),
        mic_closed: true,
        wake_phrase: "Hey Friday".to_owned(),
        nudge: "Gate changed to B14".to_owned(),
        prompts: vec![IslandPromptItem {
            id: "prompt-1".to_owned(),
            kind: PromptKind::AgentQuestion,
            agent: "Complex".to_owned(),
            session_id: "sess-42".to_owned(),
            session_title: "Wire app shell".to_owned(),
            cwd: "/home/user/FRIDAY".to_owned(),
            surface: "island".to_owned(),
            preview: "Pick one".to_owned(),
            summary: "Need a choice".to_owned(),
            questions: vec![PromptQuestion {
                id: "q-1".to_owned(),
                header: "Target".to_owned(),
                question: "Which target first?".to_owned(),
                options: vec![PromptOption {
                    label: "Windows".to_owned(),
                    description: "Run on Windows first".to_owned(),
                }],
                multi_select: true,
            }],
            created_at: "2026-12-07T12:00:00Z".to_owned(),
        }],
        local_agent_prompts: vec![IslandPromptItem {
            id: "local-1".to_owned(),
            kind: PromptKind::AgentFinished,
            agent: "Casual".to_owned(),
            session_id: "sess-99".to_owned(),
            session_title: "Cleanup".to_owned(),
            cwd: "/home/user/notes".to_owned(),
            surface: "island".to_owned(),
            preview: "Done".to_owned(),
            summary: "All clean".to_owned(),
            questions: Vec::new(),
            created_at: "2026-12-07T12:01:00Z".to_owned(),
        }],
        running_agents: vec![RunningAgentJob {
            id: "job-1".to_owned(),
            name: "Build".to_owned(),
            agent: "Complex".to_owned(),
            step: "Compiling".to_owned(),
            latest_output: "Finished dev".to_owned(),
            can_steer: true,
            step_index: 2,
            total_steps: 4,
            progress: Some(0.5),
            started_at: "2026-12-07T11:59:00Z".to_owned(),
        }],
        full_screen_video: true,
        chat: vec![ChatLine {
            id: "line-1".to_owned(),
            from_user: true,
            text: "Status?".to_owned(),
        }],
        drop_chat_kind: Some(DropChatKind::Complex),
        projects: vec![DropProject {
            title: "FRIDAY".to_owned(),
            path: "/home/user/FRIDAY".to_owned(),
            icon_path: Some("/icons/friday.png".to_owned()),
            emoji: Some("F".to_owned()),
            letters: Some("FR".to_owned()),
            color: Some("sky".to_owned()),
        }],
        drop_project_path: Some("/home/user/FRIDAY".to_owned()),
        project_picker_open: true,
        chat_replying: true,
        chat_streaming: true,
        chat_action: "Searching".to_owned(),
        can_leave_prompt_unread: true,
        face: FacePreferences {
            avatar: EyeAvatar::Sparkle,
            color: EyeColor::Mint,
            mood: FaceMood::Playful,
        },
        glass: GlassPreferences {
            style: GlassStyle::Clear,
            clarity: 0.8,
        },
        appearance: Appearance::Light,
    }
}

#[test]
fn app_state_fixtures_match_rust_shape() -> Result<(), Box<dyn std::error::Error>> {
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../ui/src/state/fixtures");
    let default_path = dir.join("default-app-state.json");
    let populated_path = dir.join("populated-app-state.json");

    let default_json = format!("{}\n", serde_json::to_string_pretty(&AppState::default())?);
    let populated_json = format!("{}\n", serde_json::to_string_pretty(&populated_sample())?);

    if std::env::var_os("FRIDAY_UPDATE_APP_STATE_FIXTURES").is_some() {
        std::fs::create_dir_all(&dir)?;
        std::fs::write(&default_path, &default_json)?;
        std::fs::write(&populated_path, &populated_json)?;
    }

    let stored_default = std::fs::read_to_string(&default_path)?;
    let stored_populated = std::fs::read_to_string(&populated_path)?;

    assert_eq!(stored_default, default_json);
    assert_eq!(stored_populated, populated_json);
    Ok(())
}
