mod actions;
mod events;
pub mod format;
pub mod progress;
mod prompts;
mod protocol;
pub mod selftest;
mod selftest_away;
mod selftest_flows;
mod selftest_harness;
#[cfg(unix)]
#[path = "socket_unix.rs"]
pub mod socket;
#[cfg(windows)]
#[path = "socket_windows.rs"]
pub mod socket;
#[cfg(windows)]
mod socket_windows_pipe;
mod state;
mod tools;
mod tools_context;
pub mod transcript;
pub mod types;

use std::fmt;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::json;
use tokio::sync::{mpsc, watch};

use crate::error::FridayError;
use crate::home::FridayHome;
use crate::log::Log;
use crate::settings::Settings;

pub use format::{compact_preview, encode_prompt_answers, fallback_summary, parse_questions};
pub use progress::{derive_step, parse_progress_counts, read_live_progress};
pub use selftest::agent_bridge_selftest;
pub use socket::{BridgeSocketServer, default_socket_path, relay};
pub use transcript::{read_first_user_prompt, read_transcript_messages, strip_scaffolding};
pub use types::{
    ActiveIdleProvider, AskFridayHandler, BridgeFuture, ConnectedSession, DEFAULT_AWAY_INTERVAL,
    DEFAULT_DONE_DELAY, FinishSummarizer, IdleProvider, IslandPromptItem, LiveProgress,
    MAX_LINE_BYTES, PhoneDispatcher, PromptAnswer, PromptKind, PromptOption, PromptQuestion,
    PromptReplyMode, PromptSubmission, SubagentBridgeHooks, SubagentSummary,
};

use socket::SocketEvent;
use state::BridgeState;

#[derive(Debug)]
pub struct AgentBridgeConfig {
    pub home: FridayHome,
    pub settings: Arc<Settings>,
    pub idle: Arc<dyn IdleProvider>,
    pub phone: Option<Arc<dyn PhoneDispatcher>>,
    pub summarizer: Option<Arc<dyn FinishSummarizer>>,
    pub ask_friday: Option<Arc<dyn AskFridayHandler>>,
    pub subagents: Option<Arc<dyn SubagentBridgeHooks>>,
    pub done_delay: Duration,
    pub away_interval: Duration,
}

impl AgentBridgeConfig {
    pub fn new(home: FridayHome, settings: Arc<Settings>) -> Self {
        Self {
            home,
            settings,
            idle: Arc::new(ActiveIdleProvider),
            phone: None,
            summarizer: None,
            ask_friday: None,
            subagents: None,
            done_delay: DEFAULT_DONE_DELAY,
            away_interval: DEFAULT_AWAY_INTERVAL,
        }
    }
}

pub(in crate::agent_bridge) struct BridgeCore {
    pub(super) home: FridayHome,
    pub(super) settings: Arc<Settings>,
    pub(super) idle: Arc<dyn IdleProvider>,
    pub(super) phone: Option<Arc<dyn PhoneDispatcher>>,
    pub(super) summarizer: Option<Arc<dyn FinishSummarizer>>,
    pub(super) ask_friday: Option<Arc<dyn AskFridayHandler>>,
    pub(super) subagents: Option<Arc<dyn SubagentBridgeHooks>>,
    pub(super) done_delay: Duration,
    pub(super) away_interval: Duration,
    pub(in crate::agent_bridge) state: Mutex<BridgeState>,
    pub(super) prompts_tx: watch::Sender<Vec<IslandPromptItem>>,
    pub(super) sessions_tx: watch::Sender<Vec<ConnectedSession>>,
}

pub struct AgentBridge {
    pub(in crate::agent_bridge) core: Arc<BridgeCore>,
}

impl fmt::Debug for AgentBridge {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AgentBridge")
            .field("home", &self.core.home)
            .finish_non_exhaustive()
    }
}

impl AgentBridge {
    pub fn new(config: AgentBridgeConfig) -> Self {
        let (prompts_tx, _) = watch::channel(Vec::new());
        let (sessions_tx, _) = watch::channel(Vec::new());
        Self {
            core: Arc::new(BridgeCore {
                home: config.home,
                settings: config.settings,
                idle: config.idle,
                phone: config.phone,
                summarizer: config.summarizer,
                ask_friday: config.ask_friday,
                subagents: config.subagents,
                done_delay: config.done_delay,
                away_interval: config.away_interval,
                state: Mutex::new(BridgeState::default()),
                prompts_tx,
                sessions_tx,
            }),
        }
    }

    pub fn socket_path(&self) -> PathBuf {
        default_socket_path(&self.core.home)
    }

    pub fn listen(&self, on: bool) -> Result<(), FridayError> {
        let running = self
            .core
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .server
            .is_some();
        if on == running {
            return Ok(());
        }
        if on {
            self.start_at(&self.socket_path())
        } else {
            self.stop();
            Ok(())
        }
    }

    pub fn start_at(&self, path: &std::path::Path) -> Result<(), FridayError> {
        let (tx, mut rx) = mpsc::unbounded_channel::<SocketEvent>();
        let server = BridgeSocketServer::start(path.to_path_buf(), tx)?;
        let core = Arc::clone(&self.core);
        let event_task = tokio::spawn(async move {
            while let Some(ev) = rx.recv().await {
                match ev {
                    SocketEvent::Message { conn_id, payload } => {
                        core.handle_message(conn_id, &payload);
                    }
                    SocketEvent::Disconnect { conn_id } => {
                        core.handle_disconnect(conn_id);
                    }
                }
            }
        });
        {
            let mut guard = self
                .core
                .state
                .lock()
                .unwrap_or_else(PoisonError::into_inner);
            if let Some(old) = guard.server.take() {
                old.stop();
            }
            if let Some(old_task) = guard.event_task.take() {
                old_task.abort();
            }
            guard.server = Some(server);
            guard.event_task = Some(event_task);
        }
        Log::write(&format!("agent bridge: listening on {}", path.display()));
        Ok(())
    }

    pub fn stop(&self) {
        let (server, event_task, away_watch, held, questions) = {
            let mut guard = self
                .core
                .state
                .lock()
                .unwrap_or_else(PoisonError::into_inner);
            let server = guard.server.take();
            let event_task = guard.event_task.take();
            let away_watch = guard.away_watch.take();
            let held: Vec<_> = guard.held_finishes.drain().map(|(_, h)| h.task).collect();
            let questions: Vec<_> = guard.friday_questions.drain().collect();
            guard.sessions.clear();
            guard.conn_to_session.clear();
            guard.greeted_conns.clear();
            guard.pending_by_id.clear();
            guard.item_to_conn.clear();
            guard.phone_dispatched_ids.clear();
            guard.interacted_ids.clear();
            (server, event_task, away_watch, held, questions)
        };
        if let Some(s) = server {
            s.stop();
        }
        if let Some(t) = event_task {
            t.abort();
        }
        if let Some(w) = away_watch {
            w.abort();
        }
        for t in held {
            t.abort();
        }
        for (_, cont) in questions {
            let _sent = cont.send(json!({ "status": "cancelled", "message": "Friday stopped" }));
        }
        self.core.publish_sessions();
        self.core.sync_prompts();
    }

    pub fn sessions(&self) -> Vec<ConnectedSession> {
        self.core.sessions_tx.borrow().clone()
    }

    pub fn subscribe_sessions(&self) -> watch::Receiver<Vec<ConnectedSession>> {
        self.core.sessions_tx.subscribe()
    }

    pub fn prompts(&self) -> Vec<IslandPromptItem> {
        self.core.prompts_tx.borrow().clone()
    }

    pub fn subscribe_prompts(&self) -> watch::Receiver<Vec<IslandPromptItem>> {
        self.core.prompts_tx.subscribe()
    }
}

impl Drop for AgentBridge {
    fn drop(&mut self) {
        self.stop();
    }
}
