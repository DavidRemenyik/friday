use base64::{Engine as _, engine::general_purpose::STANDARD};
use serde_json::Value;

use super::VoiceEvent;

pub(super) enum Incoming {
    Ready,
    Handle(String),
    GoAway,
    Speaking,
    Event(VoiceEvent),
}

pub(super) fn decode(bytes: &[u8]) -> Vec<Incoming> {
    let Ok(Value::Object(message)) = serde_json::from_slice(bytes) else {
        return Vec::new();
    };
    let mut events = Vec::new();
    if message.contains_key("setupComplete") {
        events.push(Incoming::Ready);
    }
    if let Some(update) = message
        .get("sessionResumptionUpdate")
        .filter(|update| flag(update, "resumable"))
        && let Some(handle) = update
            .get("newHandle")
            .and_then(Value::as_str)
            .filter(|handle| !handle.is_empty())
    {
        events.push(Incoming::Handle(handle.to_owned()));
    }
    if message.contains_key("goAway") {
        events.push(Incoming::GoAway);
        return events;
    }
    match message
        .get("voiceActivity")
        .and_then(|activity| activity.get("type"))
        .and_then(Value::as_str)
    {
        Some("ACTIVITY_START") => events.push(Incoming::Speaking),
        Some("ACTIVITY_END") => events.push(Incoming::Event(VoiceEvent::UserStoppedSpeaking)),
        _ => {}
    }
    if let Some(calls) = message
        .get("toolCall")
        .and_then(|call| array(call, "functionCalls"))
    {
        events.push(Incoming::Event(VoiceEvent::ToolCalls(calls)));
    }
    if let Some(ids) = message
        .get("toolCallCancellation")
        .and_then(|call| array(call, "ids"))
    {
        events.push(Incoming::Event(VoiceEvent::ToolCallsCancelled(ids)));
    }
    if let Some(content) = message.get("serverContent") {
        events.extend(content_events(content).into_iter().map(Incoming::Event));
    }
    events
}

fn content_events(content: &Value) -> Vec<VoiceEvent> {
    let mut events = Vec::new();
    if flag(content, "interrupted") {
        events.push(VoiceEvent::Interrupted);
    }
    for (field, event) in [
        (
            "inputTranscription",
            VoiceEvent::InputText as fn(String) -> VoiceEvent,
        ),
        ("outputTranscription", VoiceEvent::OutputText),
    ] {
        if let Some(text) = content
            .get(field)
            .and_then(|item| item.get("text"))
            .and_then(Value::as_str)
        {
            events.push(event(text.to_owned()));
        }
    }
    if let Some(queries) = content
        .get("groundingMetadata")
        .and_then(|meta| array::<String>(meta, "webSearchQueries"))
        .filter(|queries| !queries.is_empty())
    {
        events.push(VoiceEvent::Searched(queries));
    }
    if let Some(parts) = content
        .pointer("/modelTurn/parts")
        .and_then(Value::as_array)
    {
        for audio in parts
            .iter()
            .filter_map(|part| part.pointer("/inlineData/data").and_then(Value::as_str))
            .filter_map(|encoded| STANDARD.decode(encoded).ok())
        {
            events.push(VoiceEvent::Audio(audio));
        }
    }
    if flag(content, "turnComplete") {
        events.push(VoiceEvent::TurnComplete);
    }
    events
}

fn flag(object: &Value, key: &str) -> bool {
    object.get(key).and_then(Value::as_bool) == Some(true)
}

fn array<T: serde::de::DeserializeOwned>(object: &Value, key: &str) -> Option<Vec<T>> {
    serde_json::from_value(object.get(key)?.clone()).ok()
}
