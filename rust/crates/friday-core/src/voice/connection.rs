use std::sync::atomic::Ordering;

use futures_util::{SinkExt, StreamExt};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;

use super::inbound::{Incoming, decode};
use super::live::{Resume, Status};
use super::transport::{self, Socket};
use super::wire::{outbound, setup};
use super::{CloseReason, LiveOptions, VoiceEvent, VoiceInput};

pub(super) struct Connection<'a> {
    pub(super) socket: &'a mut Socket,
    pub(super) commands: &'a mut mpsc::Receiver<VoiceInput>,
    pub(super) events: &'a mpsc::Sender<VoiceEvent>,
    pub(super) status: &'a Status,
    pub(super) resume: &'a mut Resume,
}

#[derive(Default)]
struct AudioStream {
    speaking: bool,
    end_waiting: bool,
}

impl Connection<'_> {
    pub(super) async fn drive(self, options: &LiveOptions) -> Result<(), CloseReason> {
        let holds_turns = self.status.holds_turns.load(Ordering::Relaxed);
        transport::send(
            self.socket,
            setup(options, self.resume.handle.as_deref(), holds_turns),
        )
        .await?;
        let mut audio = AudioStream::default();
        loop {
            let bytes = tokio::select! {
                command = self.commands.recv() => {
                    let Some(command) = command else { return Err(CloseReason::Disconnected(1006)); };
                    if self.status.ready.load(Ordering::Acquire) || matches!(command, VoiceInput::DropConnection) {
                        audio.command(self.socket, command).await?;
                    }
                    continue;
                }
                message = self.socket.next() => match message {
                    Some(Ok(Message::Text(text))) => text.into(),
                    Some(Ok(Message::Binary(bytes))) => bytes,
                    Some(Ok(Message::Close(frame))) => {
                        let _acknowledged = self.socket.flush().await;
                        return Err(transport::peer_closed(frame));
                    }
                    Some(Ok(Message::Ping(_))) => {
                        self.socket.flush().await.map_err(|_| CloseReason::Disconnected(1006))?;
                        continue;
                    }
                    Some(Ok(Message::Pong(_) | Message::Frame(_))) => continue,
                    Some(Err(_)) | None => return Err(CloseReason::Disconnected(1006)),
                }
            };
            for incoming in decode(&bytes) {
                let event = match incoming {
                    Incoming::Ready => {
                        self.resume.failures = 0;
                        self.status.ready.store(true, Ordering::Release);
                        VoiceEvent::Ready {
                            resumed: self.resume.handle.is_some(),
                        }
                    }
                    Incoming::Handle(handle) => {
                        self.resume.handle = Some(handle);
                        continue;
                    }
                    Incoming::GoAway => return Ok(()),
                    Incoming::Speaking => {
                        audio.speaking = true;
                        if std::mem::take(&mut audio.end_waiting) {
                            audio
                                .command(self.socket, VoiceInput::EndAudioStream)
                                .await?;
                        }
                        continue;
                    }
                    Incoming::Event(event) => {
                        if event == VoiceEvent::UserStoppedSpeaking {
                            audio.speaking = false;
                        }
                        event
                    }
                };
                self.events
                    .send(event)
                    .await
                    .map_err(|_| CloseReason::Disconnected(1006))?;
            }
        }
    }
}

impl AudioStream {
    async fn command(&mut self, socket: &mut Socket, input: VoiceInput) -> Result<(), CloseReason> {
        match input {
            VoiceInput::DropConnection => return Err(CloseReason::Disconnected(1006)),
            VoiceInput::EndAudioStream if !self.speaking => {
                self.end_waiting = true;
                return Ok(());
            }
            VoiceInput::Audio(_) => self.end_waiting = false,
            VoiceInput::EndAudioStream
            | VoiceInput::Frame(_)
            | VoiceInput::Image { .. }
            | VoiceInput::Text(_)
            | VoiceInput::Context(_)
            | VoiceInput::ToolResponses { .. } => {}
        }
        for message in outbound(input).into_iter().flatten() {
            transport::send(socket, message).await?;
        }
        Ok(())
    }
}
