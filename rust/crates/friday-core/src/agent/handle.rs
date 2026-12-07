use std::time::Duration;

use tokio::sync::{broadcast, mpsc, oneshot, watch};

use crate::talk::{GestureEvent, WakeMatch};

use super::actor::{AgentActor, AgentDeps};
use super::types::{AgentCommand, AgentConfig, AgentMetrics, AgentNotice, AgentState};

#[derive(Debug, Clone)]
pub struct AgentHandle {
    commands: mpsc::Sender<AgentCommand>,
    state: watch::Receiver<AgentState>,
    notices: broadcast::Sender<AgentNotice>,
}

impl AgentHandle {
    pub fn spawn(config: AgentConfig, deps: AgentDeps) -> Self {
        let (commands, command_rx) = mpsc::channel(256);
        let (state_tx, state) = watch::channel(AgentState::default());
        let (notices, _) = broadcast::channel(256);
        let actor = AgentActor::new(config, deps, state_tx, notices.clone(), command_rx);
        tokio::spawn(actor.run());
        Self {
            commands,
            state,
            notices,
        }
    }

    pub fn state(&self) -> AgentState {
        self.state.borrow().clone()
    }

    pub fn subscribe_state(&self) -> watch::Receiver<AgentState> {
        self.state.clone()
    }

    pub fn subscribe_notices(&self) -> broadcast::Receiver<AgentNotice> {
        self.notices.subscribe()
    }

    pub fn start(&self) {
        self.send(AgentCommand::Start);
    }

    pub fn say(&self, text: impl Into<String>) {
        self.send(AgentCommand::Say(text.into()));
    }

    pub fn notify(&self, note: impl Into<String>) {
        self.send(AgentCommand::Notify(note.into()));
    }

    pub fn send_audio(&self, pcm: Vec<u8>) {
        self.send(AgentCommand::SendAudio(pcm));
    }

    pub fn feed_microphone(&self, pcm: Vec<u8>, level: f32) {
        self.send(AgentCommand::FeedMicrophone { pcm, level });
    }

    pub fn report_raw_mic_level(&self, level: f32) {
        self.send(AgentCommand::RawMicLevel(level));
    }

    pub fn report_output_level(&self, level: f32) {
        self.send(AgentCommand::OutputLevel(level));
    }

    pub fn notify_playback_finished(&self) {
        self.send(AgentCommand::PlaybackFinished);
    }

    pub fn toggle(&self) {
        self.send(AgentCommand::Toggle);
    }

    pub fn handle_gesture(&self, event: GestureEvent) {
        self.send(AgentCommand::Gesture(event));
    }

    pub fn handle_wake(&self, wake: WakeMatch) {
        self.send(AgentCommand::Wake(wake));
    }

    pub fn woke(&self, preroll: Vec<u8>) {
        self.send(AgentCommand::Woke(preroll));
    }

    pub fn talk_key_down(&self) {
        self.send(AgentCommand::TalkKeyDown);
    }

    pub fn talk_key_up(&self, held: bool) {
        self.send(AgentCommand::TalkKeyUp { held });
    }

    pub fn talk_key_cancelled(&self) {
        self.send(AgentCommand::TalkKeyCancelled);
    }

    pub fn end(&self, reason: impl Into<String>) {
        self.send(AgentCommand::End(reason.into()));
    }

    pub fn stop_everything(&self) {
        self.send(AgentCommand::StopEverything);
    }

    pub fn drop_connection(&self) {
        self.send(AgentCommand::DropConnection);
    }

    pub fn set_idle_timeout(&self, timeout: Option<Duration>) {
        self.send(AgentCommand::SetIdleTimeout(timeout));
    }

    pub async fn metrics(&self) -> AgentMetrics {
        let (tx, rx) = oneshot::channel();
        if self.commands.send(AgentCommand::Metrics(tx)).await.is_ok() {
            rx.await.unwrap_or_default()
        } else {
            AgentMetrics::default()
        }
    }

    pub async fn settle(&self) {
        let (tx, rx) = oneshot::channel();
        if self.commands.send(AgentCommand::Settle(tx)).await.is_ok() {
            let _done = rx.await;
        }
    }

    pub async fn shutdown(&self) {
        let (tx, rx) = oneshot::channel();
        if self.commands.send(AgentCommand::Shutdown(tx)).await.is_ok() {
            let _done = rx.await;
        }
    }

    fn send(&self, cmd: AgentCommand) {
        let _sent = self.commands.try_send(cmd);
    }
}
