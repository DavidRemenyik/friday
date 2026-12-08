use std::collections::BTreeSet;

use friday_setup::prompts::{LanguageConfig, language_instruction};

use crate::home::FridayHome;
use crate::memory::Memory;
use crate::settings::Settings;

use super::{
    ControlDoubleTap, JumpStep, LIVE_LANGUAGE_CODES, OnboardingState, PreSignInAdvance,
    TutorialStep, language_name, save_interview_to_memory, speech_language_code,
};

pub(crate) fn hooks_and_interview_selftest(home: &FridayHome) -> bool {
    let mut state = OnboardingState::new();
    state.jump(JumpStep::WhereHeardAbout);
    state.picked_discovery_channel = Some("other".to_owned());
    "Hacker News".clone_into(&mut state.other_discovery_detail);
    if state.advance_pre_sign_in()
        != (PreSignInAdvance::DiscoveryPicked {
            channel: "other".to_owned(),
            detail: Some("Hacker News".to_owned()),
        })
    {
        eprintln!("friday-onboarding: discovery advance mismatch");
        return false;
    }

    state.jump(JumpStep::SkillSelection);
    state.selected_skill_ids = ["apple-notes", "notion", "spotify"]
        .into_iter()
        .map(str::to_owned)
        .collect::<BTreeSet<_>>();
    state.unavailable_skill_ids = ["notion"].into_iter().map(str::to_owned).collect();
    if state.advance_pre_sign_in()
        != PreSignInAdvance::SkillsChosen(vec!["apple-notes".to_owned(), "spotify".to_owned()])
    {
        eprintln!("friday-onboarding: skills advance mismatch");
        return false;
    }

    state.jump(JumpStep::Subagents);
    if state.opt_out_subagents() != PreSignInAdvance::None || !state.friday_chat_opted_out {
        eprintln!("friday-onboarding: subagents opt-out mismatch");
        return false;
    }
    state.back_pre_sign_in();
    state.friday_chat_opted_out = false;
    if state.advance_pre_sign_in() != PreSignInAdvance::InstallSubagents {
        eprintln!("friday-onboarding: subagents default install mismatch");
        return false;
    }

    let memory = Memory::new(home.path());
    let mut interview = OnboardingState::new();
    interview.jump(JumpStep::FridayInterview);
    interview.note_interview_exchange("", "What are you working on these days?");
    interview.stream_interview(false, "Building a Rust");
    interview.stream_interview(false, "Building a Rust voice");
    interview.stream_interview(true, "Nice.");
    let texts: Vec<&str> = interview
        .interview_transcript
        .iter()
        .map(|l| l.text.as_str())
        .collect();
    if texts
        != [
            "What are you working on these days?",
            "Building a Rust voice",
            "Nice.",
        ]
    {
        eprintln!("friday-onboarding: interview did not stream live: {texts:?}");
        return false;
    }
    interview.note_interview_exchange(
        "Building a Rust voice assistant",
        "Nice. What eats your week?",
    );
    if interview.interview_transcript.len() != 3 {
        eprintln!("friday-onboarding: streamed interview lines were duplicated");
        return false;
    }
    interview.submit_interview_answer("Triaging email and PR reviews");
    let Some(pairs) = interview.skip_interview() else {
        eprintln!("friday-onboarding: skip_interview did not emit pairs");
        return false;
    };
    save_interview_to_memory(&pairs, &memory);
    let recent = memory.recent(10);
    let saved_ok = pairs.len() == 2
        && pairs
            .first()
            .is_some_and(|p| p.question == "What are you working on these days?")
        && pairs
            .get(1)
            .is_some_and(|p| p.question == "Nice. What eats your week?")
        && recent
            .iter()
            .any(|n| n.text.contains("Building a Rust voice assistant"))
        && recent
            .iter()
            .any(|n| n.text.contains("Triaging email and PR reviews"));
    if !saved_ok {
        eprintln!("friday-onboarding: interview memory save failed");
        return false;
    }
    true
}

pub(crate) fn languages_and_gestures_selftest(settings: &Settings) -> bool {
    let prev_app = settings.app_language();
    let prev_voice = settings.voice_language();
    if settings.set_app_language("fr").is_err() || settings.set_voice_language("es").is_err() {
        eprintln!("friday-onboarding: failed to set test languages");
        return false;
    }
    let config = LanguageConfig {
        app_language_code: "fr",
        app_language_name: language_name("fr"),
        spoken_language_name: language_name("es"),
    };
    let voice_inst = language_instruction(config, false);
    let chat_inst = language_instruction(config, true);
    let lang_ok = settings.app_language() == "fr"
        && settings.voice_language() == "es"
        && voice_inst.contains("Speak Spanish.")
        && voice_inst.contains("Reply in French.")
        && chat_inst.contains("Reply in French.")
        && speech_language_code("es") == Some("es-US")
        && speech_language_code("auto").is_none();
    let restore_ok = settings.set_app_language(&prev_app).is_ok()
        && settings.set_voice_language(&prev_voice).is_ok();
    if !lang_ok || !restore_ok {
        eprintln!("friday-onboarding: language instruction/setup check failed");
        return false;
    }

    if !LIVE_LANGUAGE_CODES.contains(&"no") {
        eprintln!("friday-onboarding: Norwegian missing from language list");
        return false;
    }
    if LIVE_LANGUAGE_CODES
        .iter()
        .any(|code| speech_language_code(code).is_none())
    {
        eprintln!("friday-onboarding: catalog lists language Live cannot speak");
        return false;
    }

    let mut tour = OnboardingState::new();
    let gestures = [
        (JumpStep::DrawDemo, TutorialStep::DrawDemo, "circle", "draw"),
        (
            JumpStep::DrawHologram,
            TutorialStep::DrawHologram,
            "tap",
            "draw",
        ),
        (
            JumpStep::DrawToAsk,
            TutorialStep::DrawToAsk,
            "draw",
            "circle",
        ),
        (
            JumpStep::FridayDrive,
            TutorialStep::FridayDrive,
            "draw",
            "drive",
        ),
        (
            JumpStep::EmailDraft,
            TutorialStep::EmailDraft,
            "dictate",
            "tap",
        ),
        (
            JumpStep::Dictation,
            TutorialStep::Dictation,
            "twice",
            "dictate",
        ),
        (
            JumpStep::EditText,
            TutorialStep::EditText,
            "dictate",
            "twice",
        ),
    ];
    for (jump, step, wrong, right) in gestures {
        tour.completed_tutorial_steps.clear();
        tour.jump(jump);
        let early = tour.note_gesture(wrong) || tour.completed_tutorial_steps.contains(&step);
        let matched = tour.note_gesture(right) && tour.completed_tutorial_steps.contains(&step);
        if early || !matched {
            eprintln!("friday-onboarding: {step:?} did not complete on its real gesture only");
            return false;
        }
    }
    true
}

pub(crate) fn control_double_tap_selftest() -> bool {
    let mut detector = ControlDoubleTap::default();
    let tap1_down = !detector.flags_changed(true, false, 1.0);
    let tap1_up = !detector.flags_changed(false, false, 1.1);
    let tap2_down = !detector.flags_changed(true, false, 1.25);
    let tap2_up = detector.flags_changed(false, false, 1.32);

    let mut slow = ControlDoubleTap::default();
    let _ = slow.flags_changed(true, false, 1.0);
    let _ = slow.flags_changed(false, false, 1.1);
    let _ = slow.flags_changed(true, false, 2.0);
    let slow_rejected = !slow.flags_changed(false, false, 2.05);

    let mut chorded = ControlDoubleTap::default();
    let _ = chorded.flags_changed(true, false, 1.0);
    let _ = chorded.flags_changed(false, false, 1.05);
    let _ = chorded.flags_changed(true, true, 1.15);
    let chord_rejected = !chorded.flags_changed(false, false, 1.2);

    let mut interrupted = ControlDoubleTap::default();
    let _ = interrupted.flags_changed(true, false, 1.0);
    let _ = interrupted.flags_changed(false, false, 1.05);
    interrupted.other_key();
    let _ = interrupted.flags_changed(true, false, 1.15);
    let key_rejected = !interrupted.flags_changed(false, false, 1.2);

    tap1_down && tap1_up && tap2_down && tap2_up && slow_rejected && chord_rejected && key_rejected
}
