mod discovery;
pub mod store;
pub mod turns;

use std::sync::Arc;

use serde_json::Value;

use crate::account::BrowserOpener;
use crate::agent_bridge::{AgentBridge, AgentBridgeConfig};
use crate::calendar::GoogleCalendar;
use crate::github::GitHub;
use crate::home::FridayHome;
use crate::secrets::Secrets;
use crate::settings::Settings;

pub use store::{ConnectionPhase, ConnectionStatus, ConnectionsStore, McpServer};
pub use turns::{UnavailableBrowserOpener, UserTurns, plain_text_from_html, rfc3986_encode};

#[derive(Debug)]
pub struct ConnectedServices {
    pub secrets: Arc<Secrets>,
    pub turns: Arc<UserTurns>,
    pub store: Arc<ConnectionsStore>,
    pub calendar: Arc<GoogleCalendar>,
    pub github: Arc<GitHub>,
    pub bridge: Arc<AgentBridge>,
}

impl ConnectedServices {
    pub fn new(
        home: FridayHome,
        settings: Arc<Settings>,
        browser: Option<Arc<dyn BrowserOpener>>,
    ) -> Self {
        let secrets = Arc::new(Secrets::for_home(&home, false));
        let turns = Arc::new(UserTurns::new());
        let store = Arc::new(ConnectionsStore::for_home(&home, dirs::home_dir()));
        let calendar = Arc::new(GoogleCalendar::new(
            Arc::clone(&secrets),
            Arc::clone(&turns),
            browser.clone(),
        ));
        let github = Arc::new(GitHub::new(
            Arc::clone(&secrets),
            Arc::clone(&turns),
            browser,
        ));
        let bridge = Arc::new(AgentBridge::new(AgentBridgeConfig::new(home, settings)));
        Self {
            secrets,
            turns,
            store,
            calendar,
            github,
            bridge,
        }
    }

    pub fn with_parts(
        secrets: Arc<Secrets>,
        turns: Arc<UserTurns>,
        store: Arc<ConnectionsStore>,
        calendar: Arc<GoogleCalendar>,
        github: Arc<GitHub>,
        bridge: Arc<AgentBridge>,
    ) -> Self {
        Self {
            secrets,
            turns,
            store,
            calendar,
            github,
            bridge,
        }
    }

    pub fn note_user_turn(&self) {
        self.turns.heard();
    }

    pub async fn dispatch_tool(&self, name: &str, args: &Value) -> Option<Value> {
        match name {
            "calendar_event" => Some(self.calendar.book(args).await),
            "calendar_day" => Some(self.calendar.open_day_tool(args)),
            "calendar_find" | "calendar_change" | "calendar_delete" | "calendar_connect" => {
                Some(self.calendar.run(name, args).await)
            }
            "github_inbox" | "github_my_work" | "github_search" | "github_read"
            | "github_comment" | "github_connect" => Some(self.github.run(name, args).await),
            "ask_question"
            | "agent_list_sessions"
            | "agent_read_context"
            | "agent_send_prompt"
            | "agent_stop"
            | "agent_answer_question" => self.bridge.run_tool(name, args).await,
            _ => None,
        }
    }
}
