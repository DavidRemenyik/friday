use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::time::Duration;

use serde_json::Value;
use tokio::sync::{mpsc, watch};
use tokio::task::JoinSet;

use crate::{Account, Settings};

use super::connection::Connection;
use super::transport;
use super::{CloseReason, CommandError, VoiceEvent, VoiceFuture, VoiceInput, VoiceSession};

#[derive(Debug)]
pub struct LiveOptions {
    pub instruction: String,
    pub declarations: Vec<Value>,
    pub voice: String,
    pub spoken_language: String,
    pub holds_turns: bool,
}

impl LiveOptions {
    pub fn from_settings(
        settings: &Settings,
        instruction: String,
        declarations: Vec<Value>,
    ) -> Self {
        Self {
            instruction,
            declarations,
            voice: settings.voice(),
            spoken_language: settings.spoken_language(),
            holds_turns: false,
        }
    }
}

#[derive(Debug)]
pub struct LiveSession {
    worker: JoinSet<()>,
    stop: watch::Sender<bool>,
    commands: mpsc::Sender<VoiceInput>,
    events: mpsc::Receiver<VoiceEvent>,
    state: Arc<Status>,
}

#[derive(Debug, Default)]
pub(super) struct Status {
    pub(super) ready: AtomicBool,
    reconnects: AtomicUsize,
    pub(super) holds_turns: AtomicBool,
}

impl LiveSession {
    pub fn open(account: Arc<Account>, options: LiveOptions) -> Self {
        let (commands, command_rx) = mpsc::channel(64);
        let (event_tx, events) = mpsc::channel(64);
        let (stop, stop_rx) = watch::channel(false);
        let state = Arc::new(Status {
            holds_turns: AtomicBool::new(options.holds_turns),
            ..Status::default()
        });
        let mut worker = JoinSet::new();
        worker.spawn(
            Driver {
                account,
                options,
                commands: command_rx,
                events: event_tx,
                status: Arc::clone(&state),
            }
            .run(stop_rx),
        );
        Self {
            worker,
            stop,
            commands,
            events,
            state,
        }
    }
}

impl VoiceSession for LiveSession {
    fn is_ready(&self) -> bool {
        self.state.ready.load(Ordering::Acquire)
    }

    fn reconnects(&self) -> usize {
        self.state.reconnects.load(Ordering::Relaxed)
    }

    fn wants_automatic_frames(&self) -> bool {
        true
    }

    fn supports_deferred_tool_reply(&self) -> bool {
        true
    }

    fn set_holds_turns(&self, holds: bool) {
        self.state.holds_turns.store(holds, Ordering::Relaxed);
    }

    fn send(&self, input: VoiceInput) -> Result<(), CommandError> {
        if self.commands.is_closed() || *self.stop.borrow() {
            return Err(CommandError::Closed);
        }
        if !self.is_ready() && !matches!(input, VoiceInput::DropConnection) {
            return Ok(());
        }
        self.commands.try_send(input).map_err(|error| match error {
            mpsc::error::TrySendError::Full(_) => CommandError::Busy,
            mpsc::error::TrySendError::Closed(_) => CommandError::Closed,
        })
    }

    fn next_event(&mut self) -> VoiceFuture<'_, Option<VoiceEvent>> {
        Box::pin(self.events.recv())
    }

    fn close(&mut self) -> VoiceFuture<'_, ()> {
        Box::pin(async {
            self.stop.send_replace(true);
            while self.worker.join_next().await.is_some() {}
            self.events.close();
            while self.events.try_recv().is_ok() {}
        })
    }
}

struct Driver {
    account: Arc<Account>,
    options: LiveOptions,
    commands: mpsc::Receiver<VoiceInput>,
    events: mpsc::Sender<VoiceEvent>,
    status: Arc<Status>,
}

#[derive(Default)]
pub(super) struct Resume {
    pub(super) handle: Option<String>,
    pub(super) failures: u32,
}

impl Driver {
    async fn run(mut self, mut stop: watch::Receiver<bool>) {
        let mut resume = Resume::default();
        loop {
            let result = tokio::select! {
                biased;
                _ = stop.changed() => break,
                result = transport::connect(&self.account) => result,
            };
            let outcome = match result {
                Ok(mut socket) => {
                    let outcome = tokio::select! {
                        biased;
                        _ = stop.changed() => {
                            transport::close(&mut socket).await;
                            break;
                        }
                        outcome = Connection {
                            socket: &mut socket, commands: &mut self.commands, events: &self.events,
                            status: &self.status, resume: &mut resume,
                        }.drive(&self.options) => outcome,
                    };
                    if outcome.is_ok() {
                        self.status.ready.store(false, Ordering::Release);
                        transport::close(&mut socket).await;
                    }
                    outcome
                }
                Err(reason) => Err(reason),
            };
            self.status.ready.store(false, Ordering::Release);
            while self.commands.try_recv().is_ok() {}
            let Err(reason) = outcome else {
                self.status.reconnects.fetch_add(1, Ordering::Relaxed);
                continue;
            };
            let Some(delay) = reconnect(reason, &mut resume, &self.events, &mut stop).await else {
                break;
            };
            self.status.reconnects.fetch_add(1, Ordering::Relaxed);
            tokio::select! {
                biased;
                _ = stop.changed() => break,
                sent = self.events.send(VoiceEvent::Reconnecting) => {
                    if sent.is_err() { break; }
                }
            }
            tokio::select! {
                biased;
                _ = stop.changed() => break,
                () = tokio::time::sleep(delay) => {}
            }
        }
        self.status.ready.store(false, Ordering::Release);
    }
}

async fn reconnect(
    reason: CloseReason,
    resume: &mut Resume,
    events: &mpsc::Sender<VoiceEvent>,
    stop: &mut watch::Receiver<bool>,
) -> Option<Duration> {
    if matches!(
        reason,
        CloseReason::Refused(_) | CloseReason::Policy(_) | CloseReason::UsageSpent
    ) || resume.failures >= 5
    {
        tokio::select! {
            _ = stop.changed() => {}
            _ = events.send(VoiceEvent::Closed(reason)) => {}
        }
        return None;
    }
    resume.failures += 1;
    if resume.failures >= 2 {
        resume.handle = None;
    }
    Some(Duration::from_millis(u64::from(resume.failures) * 400))
}
