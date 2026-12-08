use std::sync::PoisonError;

use tokio::sync::watch;

use crate::log::Log;

use super::turn::{self, TurnInput, TurnOutcome, TurnUpdate};
use super::types::{ChatMessage, ChatRole, ChatSnapshot, now_seconds};
use super::{ChatService, FRESH_AFTER_SECS};

impl ChatService {
    pub async fn send_and_wait(&self, raw_text: &str, from_island: bool) -> ChatSnapshot {
        let trimmed = raw_text.trim();
        if trimmed.is_empty() {
            return self.snapshot();
        }
        self.tools.note_user_turn();
        let now = now_seconds();
        let should_reset = {
            let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            from_island
                && !guard.replying
                && guard.last_used > 0.0
                && (now - guard.last_used) > FRESH_AFTER_SECS
        };
        if should_reset {
            let _transcript = self.new_chat();
        }

        let (turn_input, cancel_rx, reply_id, user_text) = self.begin_turn(trimmed, now);
        let outcome = turn::run_turn(
            &self.vertex,
            self.tools.as_ref(),
            turn_input,
            cancel_rx,
            |update| self.apply_turn_update(&reply_id, update),
        )
        .await;

        let learn_payload = self.finish_turn(&reply_id, &user_text, outcome);
        if let Some((user, assistant, actions)) = learn_payload {
            self.learn_exchange(&user, &assistant, &actions).await;
        }
        self.snapshot()
    }

    fn begin_turn(
        &self,
        trimmed: &str,
        now: f64,
    ) -> (TurnInput, watch::Receiver<bool>, String, String) {
        let (history, reply_id, chat_id, mode, rx) = {
            let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            if let Some(prev) = guard.cancel_tx.take() {
                let _sent = prev.send(true);
            }
            guard.last_used = now;
            if guard.chat.title.is_empty() {
                guard.chat.title = trimmed.chars().take(60).collect();
            }
            guard
                .chat
                .messages
                .push(ChatMessage::new(ChatRole::User, trimmed));
            let history = guard.chat.messages.clone();
            let mut reply_msg = ChatMessage::new(ChatRole::Friday, "");
            reply_msg.mode = Some(guard.mode);
            let reply_id = reply_msg.id.clone();
            guard.chat.messages.push(reply_msg);
            guard.replying = true;
            guard.streaming = false;
            guard.action.clear();
            guard.failure = None;
            guard.reply_id = Some(reply_id.clone());
            let (tx, rx) = watch::channel(false);
            guard.cancel_tx = Some(tx);
            let snap = guard.snapshot();
            let _prev = self.state_tx.send_replace(snap);
            (history, reply_id, guard.chat.id.clone(), guard.mode, rx)
        };
        let instruction = self.instruction();
        let attachments = self.attachments(&chat_id, trimmed);
        (
            TurnInput {
                instruction,
                history,
                attachments,
                mode,
            },
            rx,
            reply_id,
            trimmed.to_owned(),
        )
    }

    fn apply_turn_update(&self, reply_id: &str, update: TurnUpdate) {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.reply_id.as_deref() != Some(reply_id) {
            return;
        }
        match update {
            TurnUpdate::TextDelta(piece) => {
                if let Some(msg) = guard
                    .chat
                    .messages
                    .iter_mut()
                    .rev()
                    .find(|m| m.id == reply_id)
                {
                    msg.text.push_str(&piece);
                }
                guard.streaming = guard.action.is_empty();
            }
            TurnUpdate::ThoughtDelta(piece) => {
                if let Some(msg) = guard
                    .chat
                    .messages
                    .iter_mut()
                    .rev()
                    .find(|m| m.id == reply_id)
                {
                    msg.thought.push_str(&piece);
                }
            }
            TurnUpdate::Action(label) => {
                if !label.is_empty()
                    && let Some(msg) = guard
                        .chat
                        .messages
                        .iter_mut()
                        .rev()
                        .find(|m| m.id == reply_id)
                    && msg.actions.last().map(String::as_str) != Some(label.as_str())
                {
                    msg.actions.push(label.clone());
                }
                guard.action = label;
                let has_text = guard
                    .chat
                    .messages
                    .iter()
                    .rev()
                    .find(|m| m.id == reply_id)
                    .is_some_and(|m| !m.text.is_empty());
                guard.streaming = has_text && guard.action.is_empty();
            }
        }
        let snap = guard.snapshot();
        let _prev = self.state_tx.send_replace(snap);
    }

    fn finish_turn(
        &self,
        reply_id: &str,
        user_text: &str,
        outcome: TurnOutcome,
    ) -> Option<(String, String, Vec<String>)> {
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        if let TurnOutcome::Failed(err) = outcome {
            Log::write(&format!("chat: failed: {err}"));
            guard.failure = Some(err);
        }
        if let Some(pos) = guard.chat.messages.iter().position(|m| m.id == reply_id)
            && guard.chat.messages.get(pos).is_some_and(|m| !m.answered())
        {
            guard.chat.messages.remove(pos);
        }
        guard.chat.updated = now_seconds();
        guard.last_used = guard.chat.updated;
        guard.replying = false;
        guard.streaming = false;
        guard.action.clear();
        guard.reply_id = None;
        guard.cancel_tx = None;
        let base = guard
            .store
            .entries()
            .get(&guard.chat.id)
            .and_then(|e| e.base);
        let chat_copy = guard.chat.clone();
        if let Err(err) = guard.store.put(&chat_copy, base, true) {
            Log::write(&format!("chat: failed to save history: {err}"));
        }
        let learn_data = guard
            .chat
            .messages
            .iter()
            .rev()
            .find(|m| m.id == reply_id && m.answered())
            .filter(|_| guard.learned_reply_id.as_deref() != Some(reply_id))
            .map(|m| (user_text.to_owned(), m.text.clone(), m.actions.clone()));
        if learn_data.is_some() {
            guard.learned_reply_id = Some(reply_id.to_owned());
        }
        let snap = guard.snapshot();
        let _prev = self.state_tx.send_replace(snap);
        learn_data
    }
}
