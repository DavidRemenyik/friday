use super::{
    FridayContext, LanguageConfig, TutorialStep, friday, language_instruction, memory_consolidate,
    memory_learn, onboarding,
};
use crate::platform::Platform;
use crate::tools::{DeclarationOptions, declarations};

fn sample_context(platform: Platform, chat: bool) -> FridayContext<'static> {
    FridayContext {
        platform,
        chat,
        language: LanguageConfig {
            app_language_code: "en",
            app_language_name: Some("English"),
            spoken_language_name: None,
        },
        core: "Likes concise answers.",
        recent_sessions: &["First", "Second"],
        procedures: &["Open browser"],
        date: "Monday, December 7, 2026 at 10:00",
        screens: "Screen 1 (1920x1080)",
        skill_blocks: &["", "Skill A", "Skill B"],
    }
}

#[test]
fn platform_slots_substitute_mac_terms_on_windows_and_linux() {
    for platform in [Platform::Windows, Platform::Linux] {
        let p = platform.profile();
        let chat_prompt = friday(&sample_context(platform, true));
        assert!(chat_prompt.contains(p.machine));
        assert!(chat_prompt.contains(p.projects_dir));
        assert!(!chat_prompt.contains("Mac"));

        let interview = onboarding(platform, Some(TutorialStep::FridayInterview), false);
        assert!(interview.contains(p.machine));
        assert!(!interview.contains("Mac"));

        assert!(!memory_learn(platform).contains("Mac"));
        assert!(!memory_consolidate(platform).contains("Mac"));

        let chat_tools = declarations(&DeclarationOptions::chat(platform));
        let serialized = serde_json::to_string(&chat_tools).unwrap_or_default();
        assert!(!serialized.contains("macOS"));
        assert!(!serialized.contains("Safari"));
        assert!(!serialized.contains("Cmd+Z"));
        assert!(!serialized.contains("zsh"));
        assert!(serialized.contains(p.os_name));
        assert!(serialized.contains(p.shell_name));
        assert!(serialized.contains(p.undo_shortcut));
    }
}

#[test]
fn language_instruction_routes_voice_and_chat_languages() {
    let en_default = LanguageConfig {
        app_language_code: "en",
        app_language_name: Some("English"),
        spoken_language_name: None,
    };
    assert_eq!(
        language_instruction(en_default, false),
        "Speak the language the user speaks to you."
    );
    assert_eq!(
        language_instruction(en_default, true),
        "Reply in the language the user writes in."
    );

    let mixed = LanguageConfig {
        app_language_code: "nb",
        app_language_name: Some("Norwegian"),
        spoken_language_name: Some("English"),
    };
    assert_eq!(
        language_instruction(mixed, false),
        "Speak English. Reply in Norwegian."
    );
    assert_eq!(language_instruction(mixed, true), "Reply in Norwegian.");

    let same = LanguageConfig {
        app_language_code: "nb",
        app_language_name: Some("Norwegian"),
        spoken_language_name: Some("norwegian"),
    };
    assert_eq!(language_instruction(same, false), "Speak norwegian.");
}

#[test]
fn friday_context_reverses_sessions_and_handles_empty_fallbacks() {
    let populated = friday(&sample_context(Platform::Mac, false));
    let second_pos = populated.find("- Second");
    let first_pos = populated.find("- First");
    assert!(second_pos < first_pos);
    assert!(populated.ends_with("Skill A\n\nSkill B"));

    let empty = friday(&FridayContext {
        platform: Platform::Mac,
        chat: true,
        language: LanguageConfig::default(),
        core: "   \n ",
        recent_sessions: &[],
        procedures: &[],
        date: "ignored",
        screens: "Screen 1",
        skill_blocks: &["", ""],
    });
    assert!(empty.contains("(nothing yet; you are just getting to know them)"));
    assert!(empty.contains("Recent conversations:\n(none yet)"));
    assert!(empty.ends_with("Saved procedures:\n(none yet)"));
}

#[test]
fn onboarding_returns_empty_for_uncoached_steps_and_no_greeting() {
    assert_eq!(onboarding(Platform::Mac, None, false), "");
    assert_ne!(onboarding(Platform::Mac, None, true), "");
    assert_eq!(
        onboarding(Platform::Mac, Some(TutorialStep::MicCheck), true),
        ""
    );
    assert_ne!(
        onboarding(Platform::Mac, Some(TutorialStep::VoiceHello), false),
        ""
    );
}
