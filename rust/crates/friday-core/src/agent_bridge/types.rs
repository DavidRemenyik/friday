use std::collections::BTreeMap;
use std::fmt;
use std::future::Future;
use std::pin::Pin;
use std::time::{Duration, SystemTime};

use serde::{Deserialize, Serialize};
use serde_json::Value;

pub type BridgeFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

pub const MAX_LINE_BYTES: usize = 256 * 1024;
pub const DEFAULT_DONE_DELAY: Duration = Duration::from_secs(1);
pub const DEFAULT_AWAY_INTERVAL: Duration = Duration::from_secs(5);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PromptKind {
    AgentQuestion,
    AgentFinished,
    FridayQuestion,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PromptReplyMode {
    Direct,
    AskFriday,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PromptOption {
    pub label: String,
    #[serde(default)]
    pub description: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PromptQuestion {
    pub id: String,
    pub header: String,
    pub question: String,
    #[serde(default)]
    pub options: Vec<PromptOption>,
    #[serde(default)]
    pub multi_select: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct PromptAnswer {
    #[serde(default)]
    pub selected: Vec<String>,
    #[serde(default)]
    pub text: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PromptSubmission {
    pub item_id: String,
    pub mode: PromptReplyMode,
    pub answers: BTreeMap<String, PromptAnswer>,
    pub text: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IslandPromptItem {
    pub id: String,
    pub kind: PromptKind,
    pub agent: String,
    pub session_id: String,
    pub session_title: String,
    pub cwd: String,
    pub surface: String,
    pub preview: String,
    pub summary: String,
    pub questions: Vec<PromptQuestion>,
    pub created_at: SystemTime,
}

impl IslandPromptItem {
    pub fn source_label(&self) -> &str {
        if self.session_title.is_empty() {
            &self.agent
        } else {
            &self.session_title
        }
    }

    pub const fn is_question(&self) -> bool {
        matches!(
            self.kind,
            PromptKind::AgentQuestion | PromptKind::FridayQuestion
        )
    }
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct LiveProgress {
    pub output: String,
    pub step: String,
    pub step_index: usize,
    pub total_steps: usize,
    pub progress: Option<f64>,
}

impl LiveProgress {
    pub fn apply(&mut self, done: usize, total: usize, now: &str) {
        self.step_index = done.min(total.saturating_sub(1));
        self.total_steps = total;
        #[expect(
            clippy::cast_precision_loss,
            reason = "todo counts are tiny integers well within f64 exact range"
        )]
        let ratio = done as f64 / total as f64;
        self.progress = Some(ratio);
        if !now.is_empty() && !now.to_lowercase().starts_with("none") {
            now.clone_into(&mut self.step);
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct ConnectedSession {
    pub conn_id: u64,
    pub agent: String,
    pub session_id: String,
    pub title: String,
    pub cwd: String,
    pub surface: String,
    pub pid: i64,
    pub tty: String,
    pub pane_id: String,
    pub transcript_path: String,
    pub state: String,
    pub latest_output: String,
    pub step: String,
    pub step_index: usize,
    pub total_steps: usize,
    pub progress: Option<f64>,
    pub capabilities: Vec<String>,
    pub thread_id: String,
}

pub trait IdleProvider: Send + Sync + fmt::Debug {
    fn is_user_away(&self) -> bool;
}

#[derive(Debug, Default)]
pub struct ActiveIdleProvider;

impl IdleProvider for ActiveIdleProvider {
    fn is_user_away(&self) -> bool {
        false
    }
}

pub trait PhoneDispatcher: Send + Sync + fmt::Debug {
    fn publish(&self, item: IslandPromptItem) -> BridgeFuture<'_, ()>;
    fn clear(&self, id: String) -> BridgeFuture<'_, ()>;
}

pub trait FinishSummarizer: Send + Sync + fmt::Debug {
    fn summarize(
        &self,
        agent: String,
        title: String,
        session_prompt: String,
        last_user: String,
        assistant: String,
    ) -> BridgeFuture<'_, Option<String>>;
}

pub trait AskFridayHandler: Send + Sync + fmt::Debug {
    fn open_ask_friday(&self, item: IslandPromptItem, submission: PromptSubmission);
}

#[derive(Debug, Clone)]
pub struct SubagentSummary {
    pub agent: String,
    pub thread_id: String,
    pub title: String,
    pub folder: String,
    pub stage: String,
}

pub trait SubagentBridgeHooks: Send + Sync + fmt::Debug {
    fn has_handoff_thread(&self, thread_id: &str) -> bool;
    fn label(&self, agent: &str) -> String {
        agent.to_owned()
    }
    fn list_subagents(&self) -> Vec<SubagentSummary> {
        Vec::new()
    }
    fn read_subagent_messages(
        &self,
        _thread_id: &str,
        _limit: usize,
    ) -> BridgeFuture<'_, Option<Vec<Value>>> {
        Box::pin(async { None })
    }
    fn stop_thread(&self, _thread_id: &str) -> BridgeFuture<'_, Value> {
        Box::pin(async {
            serde_json::json!({ "error": "Stopping sub-agent threads is not wired yet." })
        })
    }
}
