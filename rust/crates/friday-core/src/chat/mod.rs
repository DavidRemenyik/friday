mod context;
mod request;
pub mod selftest;
mod selftest_mock;
mod session;
pub mod store;
pub mod tools;
pub mod turn;
pub mod types;

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fmt;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::Value;
use tokio::sync::watch;

use crate::connections::ConnectedServices;
use crate::home::FridayHome;
use crate::memory::{Memory, VertexMemoryModel};
use crate::model::Vertex;
use crate::plugins::PluginManager;
use crate::provider::EventStream;
use crate::settings::Settings;

pub use selftest::selftest;
pub use store::ChatStore;
pub use tools::{ChatToolRegistry, DefaultChatTools, describe_tool, finish_tool_result};
pub use types::{
    Chat, ChatError, ChatLine, ChatMessage, ChatMode, ChatRole, ChatSnapshot, ChatSummary,
    DropProjectContext,
};

pub(super) const FRESH_AFTER_SECS: f64 = 30.0 * 60.0;

pub(super) struct ChatInner {
    pub(super) chat: Chat,
    pub(super) store: ChatStore,
    pub(super) replying: bool,
    pub(super) streaming: bool,
    pub(super) action: String,
    pub(super) failure: Option<String>,
    pub(super) reply_id: Option<String>,
    pub(super) mode: ChatMode,
    pub(super) last_used: f64,
    pub(super) learned_reply_id: Option<String>,
    pub(super) consolidated_chat_id: Option<String>,
    pub(super) recalled_by_chat: HashMap<String, HashSet<String>>,
    pub(super) drop_project: Option<DropProjectContext>,
    pub(super) cancel_tx: Option<watch::Sender<bool>>,
}

impl ChatInner {
    pub(super) fn snapshot(&self) -> ChatSnapshot {
        ChatSnapshot {
            chat: self.chat.clone(),
            summaries: self.store.summaries(),
            replying: self.replying,
            streaming: self.streaming,
            action: self.action.clone(),
            failure: self.failure.clone(),
            reply_id: self.reply_id.clone(),
            mode: self.mode,
        }
    }
}

pub struct ChatService {
    home: FridayHome,
    settings: Arc<Settings>,
    pub(super) vertex: Vertex,
    memory: Arc<Memory>,
    pub(super) tools: Arc<dyn ChatToolRegistry>,
    pub(super) inner: Mutex<ChatInner>,
    pub(super) state_tx: watch::Sender<ChatSnapshot>,
}

impl fmt::Debug for ChatService {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ChatService")
            .field("home", &self.home)
            .finish_non_exhaustive()
    }
}

impl ChatService {
    pub fn new(
        home: FridayHome,
        settings: Arc<Settings>,
        vertex: Vertex,
        memory: Arc<Memory>,
        plugins: Option<Arc<PluginManager>>,
    ) -> Self {
        let services = Arc::new(ConnectedServices::new(
            home.clone(),
            Arc::clone(&settings),
            None,
        ));
        Self::with_services(home, settings, vertex, memory, plugins, services)
    }

    pub fn with_services(
        home: FridayHome,
        settings: Arc<Settings>,
        vertex: Vertex,
        memory: Arc<Memory>,
        plugins: Option<Arc<PluginManager>>,
        services: Arc<ConnectedServices>,
    ) -> Self {
        let folder = home.join("chats");
        let tools = Arc::new(DefaultChatTools::with_services(
            home.clone(),
            Arc::clone(&memory),
            plugins,
            Some(Arc::clone(vertex.provider())),
            Some(services),
        ));
        Self::with_tools(home, folder, settings, vertex, memory, tools)
    }

    pub fn with_tools(
        home: FridayHome,
        folder: PathBuf,
        settings: Arc<Settings>,
        vertex: Vertex,
        memory: Arc<Memory>,
        tools: Arc<dyn ChatToolRegistry>,
    ) -> Self {
        let store = ChatStore::open(folder);
        let inner = ChatInner {
            chat: Chat::empty(),
            store,
            replying: false,
            streaming: false,
            action: String::new(),
            failure: None,
            reply_id: None,
            mode: ChatMode::Thinking,
            last_used: 0.0,
            learned_reply_id: None,
            consolidated_chat_id: None,
            recalled_by_chat: HashMap::new(),
            drop_project: None,
            cancel_tx: None,
        };
        let initial = inner.snapshot();
        let (state_tx, _) = watch::channel(initial);
        Self {
            home,
            settings,
            vertex,
            memory,
            tools,
            inner: Mutex::new(inner),
            state_tx,
        }
    }

    pub fn subscribe(&self) -> watch::Receiver<ChatSnapshot> {
        self.state_tx.subscribe()
    }

    pub fn snapshot(&self) -> ChatSnapshot {
        self.state_tx.borrow().clone()
    }

    pub fn set_drop_project(&self, project: Option<DropProjectContext>) {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard.drop_project = project;
    }

    pub fn declarations(&self) -> Vec<Value> {
        self.tools.declarations()
    }

    pub fn describe_tool(&self, name: &str, args: &Value) -> String {
        self.tools.describe(name, args)
    }

    pub async fn run_tool(&self, name: &str, args: Value) -> Value {
        self.tools.run(name, args).await
    }

    pub fn stream_turn(&self, model: &str, body: &Value, timeout: Duration) -> EventStream {
        self.vertex.stream_events(model, body, timeout, None)
    }

    pub fn instruction(&self) -> String {
        let project = self
            .inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .drop_project
            .clone();
        context::build_instruction(&self.memory, &self.settings, project.as_ref())
    }

    pub fn attachments(&self, chat_id: &str, latest_user_text: &str) -> Vec<Value> {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let seen = guard
            .recalled_by_chat
            .entry(chat_id.to_owned())
            .or_default();
        context::build_attachments(&self.memory, seen, latest_user_text)
    }

    pub fn cancel(&self) {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(tx) = guard.cancel_tx.take() {
            let _sent = tx.send(true);
        }
        if guard.replying {
            guard.replying = false;
            guard.streaming = false;
            guard.action.clear();
            guard.reply_id = None;
            let snap = guard.snapshot();
            let _prev = self.state_tx.send_replace(snap);
        }
    }

    pub fn new_chat(&self) -> Option<String> {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(tx) = guard.cancel_tx.take() {
            let _sent = tx.send(true);
        }
        let chat_id = guard.chat.id.clone();
        let transcript = if guard.consolidated_chat_id.as_deref() == Some(chat_id.as_str()) {
            None
        } else {
            let t = context::format_transcript(&guard.chat);
            if t.is_some() {
                guard.consolidated_chat_id = Some(chat_id.clone());
                guard.recalled_by_chat.remove(&chat_id);
            }
            t
        };
        guard.chat = Chat::empty();
        guard.replying = false;
        guard.streaming = false;
        guard.action.clear();
        guard.failure = None;
        guard.reply_id = None;
        let snap = guard.snapshot();
        let _prev = self.state_tx.send_replace(snap);
        transcript
    }

    pub async fn learn_exchange(&self, user: &str, assistant: &str, actions: &[String]) {
        let model = VertexMemoryModel::new(self.vertex.clone());
        self.memory.learn(&model, user, assistant, actions).await;
    }

    pub async fn consolidate_transcript(&self, transcript: &str) {
        let model = VertexMemoryModel::new(self.vertex.clone());
        self.memory.consolidate(&model, transcript).await;
    }

    pub fn store_snapshot(&self) -> (BTreeMap<String, String>, String) {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard.store.reload_index();
        let active_id = if guard.chat.messages.is_empty() {
            guard
                .store
                .summaries()
                .first()
                .map_or_else(|| guard.chat.id.clone(), |s| s.id.clone())
        } else {
            guard.chat.id.clone()
        };
        (guard.store.snapshot_files(), active_id)
    }

    pub fn store_write(&self, name: &str, content: &str) -> Result<(), ChatError> {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard.store.write_raw(name, content)
    }

    pub fn store_delete(&self, name: &str) -> Result<(), ChatError> {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard.store.delete_raw(name)
    }
}
