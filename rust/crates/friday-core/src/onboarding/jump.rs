use serde::{Deserialize, Serialize};

use super::types::{PreSignInStep, TutorialStep};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum JumpStep {
    WhatIsFriday,
    WhereFridayLives,
    FridayGetsLost,
    WhereHeardAbout,
    PickLanguage,
    PickVoiceLanguage,
    OpenFriday,
    Hatched,
    SkillSelection,
    Subagents,
    ReadyToStart,
    NotchPermissions,
    TourInvite,
    MicCheck,
    SpeakerCheck,
    VoiceHello,
    FridayInterview,
    DrawDemo,
    DrawHologram,
    DrawToAsk,
    FridayDrive,
    TextMode,
    EmailDraft,
    Dictation,
    EditText,
    Finale,
    SkipWinBack,
    Completed,
}

impl JumpStep {
    pub const SCREENSHOT_MATRIX: &[Self] = &[
        Self::WhatIsFriday,
        Self::WhereFridayLives,
        Self::FridayGetsLost,
        Self::WhereHeardAbout,
        Self::PickLanguage,
        Self::PickVoiceLanguage,
        Self::OpenFriday,
        Self::Hatched,
        Self::SkillSelection,
        Self::Subagents,
        Self::ReadyToStart,
        Self::NotchPermissions,
        Self::TourInvite,
        Self::MicCheck,
        Self::SpeakerCheck,
        Self::VoiceHello,
        Self::FridayInterview,
        Self::DrawDemo,
        Self::DrawHologram,
        Self::DrawToAsk,
        Self::FridayDrive,
        Self::TextMode,
        Self::EmailDraft,
        Self::Dictation,
        Self::EditText,
        Self::Finale,
        Self::SkipWinBack,
        Self::Completed,
    ];

    pub const fn as_str(self) -> &'static str {
        match self {
            Self::WhatIsFriday => "whatIsFriday",
            Self::WhereFridayLives => "whereFridayLives",
            Self::FridayGetsLost => "fridayGetsLost",
            Self::WhereHeardAbout => "whereHeardAbout",
            Self::PickLanguage => "pickLanguage",
            Self::PickVoiceLanguage => "pickVoiceLanguage",
            Self::OpenFriday => "openFriday",
            Self::Hatched => "hatched",
            Self::SkillSelection => "skillSelection",
            Self::Subagents => "subagents",
            Self::ReadyToStart => "readyToStart",
            Self::NotchPermissions => "notchPermissions",
            Self::TourInvite => "tourInvite",
            Self::MicCheck => "micCheck",
            Self::SpeakerCheck => "speakerCheck",
            Self::VoiceHello => "voiceHello",
            Self::FridayInterview => "fridayInterview",
            Self::DrawDemo => "drawDemo",
            Self::DrawHologram => "drawHologram",
            Self::DrawToAsk => "drawToAsk",
            Self::FridayDrive => "fridayDrive",
            Self::TextMode => "textMode",
            Self::EmailDraft => "emailDraft",
            Self::Dictation => "dictation",
            Self::EditText => "editText",
            Self::Finale => "finale",
            Self::SkipWinBack => "skipWinBack",
            Self::Completed => "completed",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        Self::SCREENSHOT_MATRIX
            .iter()
            .copied()
            .find(|step| step.as_str() == raw)
    }

    pub const fn as_pre_sign_in(self) -> Option<PreSignInStep> {
        match self {
            Self::WhatIsFriday => Some(PreSignInStep::WhatIsFriday),
            Self::WhereFridayLives => Some(PreSignInStep::WhereFridayLives),
            Self::FridayGetsLost => Some(PreSignInStep::FridayGetsLost),
            Self::WhereHeardAbout => Some(PreSignInStep::WhereHeardAbout),
            Self::PickLanguage => Some(PreSignInStep::PickLanguage),
            Self::PickVoiceLanguage => Some(PreSignInStep::PickVoiceLanguage),
            Self::OpenFriday => Some(PreSignInStep::OpenFriday),
            Self::Hatched => Some(PreSignInStep::Hatched),
            Self::SkillSelection => Some(PreSignInStep::SkillSelection),
            Self::Subagents => Some(PreSignInStep::Subagents),
            Self::ReadyToStart => Some(PreSignInStep::ReadyToStart),
            Self::NotchPermissions
            | Self::TourInvite
            | Self::MicCheck
            | Self::SpeakerCheck
            | Self::VoiceHello
            | Self::FridayInterview
            | Self::DrawDemo
            | Self::DrawHologram
            | Self::DrawToAsk
            | Self::FridayDrive
            | Self::TextMode
            | Self::EmailDraft
            | Self::Dictation
            | Self::EditText
            | Self::Finale
            | Self::SkipWinBack
            | Self::Completed => None,
        }
    }

    pub const fn as_tutorial(self) -> Option<TutorialStep> {
        match self {
            Self::MicCheck => Some(TutorialStep::MicCheck),
            Self::SpeakerCheck => Some(TutorialStep::SpeakerCheck),
            Self::VoiceHello => Some(TutorialStep::VoiceHello),
            Self::FridayInterview => Some(TutorialStep::FridayInterview),
            Self::DrawDemo => Some(TutorialStep::DrawDemo),
            Self::DrawHologram => Some(TutorialStep::DrawHologram),
            Self::DrawToAsk => Some(TutorialStep::DrawToAsk),
            Self::FridayDrive => Some(TutorialStep::FridayDrive),
            Self::TextMode => Some(TutorialStep::TextMode),
            Self::EmailDraft => Some(TutorialStep::EmailDraft),
            Self::Dictation => Some(TutorialStep::Dictation),
            Self::EditText => Some(TutorialStep::EditText),
            Self::Finale => Some(TutorialStep::Finale),
            Self::WhatIsFriday
            | Self::WhereFridayLives
            | Self::FridayGetsLost
            | Self::WhereHeardAbout
            | Self::PickLanguage
            | Self::PickVoiceLanguage
            | Self::OpenFriday
            | Self::Hatched
            | Self::SkillSelection
            | Self::Subagents
            | Self::ReadyToStart
            | Self::NotchPermissions
            | Self::TourInvite
            | Self::SkipWinBack
            | Self::Completed => None,
        }
    }
}
