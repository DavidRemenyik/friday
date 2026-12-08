use friday_core::onboarding::{InterviewLine, JumpStep, OnboardingState, TutorialStep};

pub(super) fn base_state_for_step(step: JumpStep) -> OnboardingState {
    let mut state = OnboardingState::new();
    state.clean_capture_mode = true;
    state.show_step_jumper = false;
    state.can_talk = true;
    state.can_drive = true;
    state.jump(step);
    state
}

pub(super) fn mark_tutorial_completed(state: &mut OnboardingState, step: TutorialStep) {
    state.completed_tutorial_steps.insert(step);
    match step {
        TutorialStep::MicCheck => {
            state.mic_level = 0.72;
            state.mic_levels_history = vec![
                0.15, 0.28, 0.45, 0.62, 0.78, 0.64, 0.52, 0.70, 0.85, 0.72, 0.58, 0.40, 0.66, 0.74,
                0.50, 0.35, 0.22, 0.18,
            ];
            state.mic_confirmed = true;
        }
        TutorialStep::SpeakerCheck => {
            state.speaker_volume_percent = 50;
            state.speaker_confirmed = true;
        }
        TutorialStep::VoiceHello => {
            "done".clone_into(&mut state.voice_hello_state);
            "Nice to meet you!".clone_into(&mut state.voice_hello_reply);
        }
        TutorialStep::FridayInterview => {
            state.interview_transcript = vec![
                InterviewLine {
                    id: "line-1".to_owned(),
                    from_friday: true,
                    text: "What are you working on these days?".to_owned(),
                },
                InterviewLine {
                    id: "line-2".to_owned(),
                    from_friday: false,
                    text: "Building Friday for Linux and Windows.".to_owned(),
                },
            ];
            state.interview_done = true;
        }
        TutorialStep::Finale => state.finale_drawing_shown = true,
        TutorialStep::DrawDemo
        | TutorialStep::DrawHologram
        | TutorialStep::DrawToAsk
        | TutorialStep::FridayDrive
        | TutorialStep::TextMode
        | TutorialStep::EmailDraft
        | TutorialStep::Dictation
        | TutorialStep::EditText => {}
    }
}
