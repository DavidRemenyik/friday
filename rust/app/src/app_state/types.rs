use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum AgentPhase {
    #[default]
    Idle,
    Connecting,
    Listening,
    Thinking,
    Speaking,
    Acting,
    Error,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum DropAction {
    Chat,
    Dashboard,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum DropChatKind {
    Casual,
    Complex,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum PromptKind {
    AgentQuestion,
    AgentFinished,
    FridayQuestion,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum PromptReplyMode {
    Direct,
    AskFriday,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum EyeAvatar {
    #[default]
    Classic,
    Glow,
    Sparkle,
    Pixel,
    Beads,
}

impl EyeAvatar {
    pub(crate) fn parse(raw: &str) -> Option<Self> {
        match raw.trim() {
            "classic" => Some(Self::Classic),
            "glow" => Some(Self::Glow),
            "sparkle" => Some(Self::Sparkle),
            "pixel" => Some(Self::Pixel),
            "beads" => Some(Self::Beads),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum EyeColor {
    #[default]
    White,
    Mint,
    Sky,
    Lavender,
    Pink,
    Amber,
}

impl EyeColor {
    pub(crate) fn parse(raw: &str) -> Option<Self> {
        match raw.trim() {
            "white" => Some(Self::White),
            "mint" => Some(Self::Mint),
            "sky" => Some(Self::Sky),
            "lavender" => Some(Self::Lavender),
            "pink" => Some(Self::Pink),
            "amber" => Some(Self::Amber),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum FaceMood {
    #[default]
    Happy,
    Playful,
    Calm,
    Sassy,
}

impl FaceMood {
    pub(crate) fn parse(raw: &str) -> Option<Self> {
        match raw.trim() {
            "happy" => Some(Self::Happy),
            "playful" => Some(Self::Playful),
            "calm" => Some(Self::Calm),
            "sassy" => Some(Self::Sassy),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum GlassStyle {
    #[default]
    Tinted,
    Clear,
    Solid,
}

impl GlassStyle {
    pub(crate) fn parse(raw: &str) -> Option<Self> {
        match raw.trim() {
            "tinted" => Some(Self::Tinted),
            "clear" => Some(Self::Clear),
            "solid" => Some(Self::Solid),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum Appearance {
    #[default]
    Dark,
    Light,
}

impl Appearance {
    pub(crate) fn parse(raw: &str) -> Option<Self> {
        match raw.trim() {
            "dark" => Some(Self::Dark),
            "light" => Some(Self::Light),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct DropProject {
    pub(crate) title: String,
    pub(crate) path: String,
    pub(crate) icon_path: Option<String>,
    pub(crate) emoji: Option<String>,
    pub(crate) letters: Option<String>,
    pub(crate) color: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct ChatLine {
    pub(crate) id: String,
    pub(crate) from_user: bool,
    pub(crate) text: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct PromptOption {
    pub(crate) label: String,
    pub(crate) description: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct PromptQuestion {
    pub(crate) id: String,
    pub(crate) header: String,
    pub(crate) question: String,
    pub(crate) options: Vec<PromptOption>,
    pub(crate) multi_select: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct IslandPromptItem {
    pub(crate) id: String,
    pub(crate) kind: PromptKind,
    pub(crate) agent: String,
    #[serde(rename = "sessionID")]
    pub(crate) session_id: String,
    pub(crate) session_title: String,
    pub(crate) cwd: String,
    pub(crate) surface: String,
    pub(crate) preview: String,
    pub(crate) summary: String,
    pub(crate) questions: Vec<PromptQuestion>,
    pub(crate) created_at: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct RunningAgentJob {
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) agent: String,
    pub(crate) step: String,
    pub(crate) latest_output: String,
    pub(crate) can_steer: bool,
    pub(crate) step_index: u32,
    pub(crate) total_steps: u32,
    pub(crate) progress: Option<f64>,
    pub(crate) started_at: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct FacePreferences {
    pub(crate) avatar: EyeAvatar,
    pub(crate) color: EyeColor,
    pub(crate) mood: FaceMood,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct GlassPreferences {
    pub(crate) style: GlassStyle,
    pub(crate) clarity: f64,
}

impl Default for GlassPreferences {
    fn default() -> Self {
        Self {
            style: GlassStyle::Tinted,
            clarity: 0.55,
        }
    }
}
