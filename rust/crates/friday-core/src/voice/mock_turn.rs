use serde_json::json;

use super::mock::{MockError, check};
use super::{LiveSession, VoiceEvent, VoiceInput, VoiceSession};

pub(super) async fn caller(mut session: LiveSession) -> Result<(), MockError> {
    check(
        session.next_event().await == Some(VoiceEvent::Ready { resumed: false }),
        "ready",
    )?;
    for input in [
        VoiceInput::Text("Hello".to_owned()),
        VoiceInput::Audio(vec![1, 0, 255, 255]),
        VoiceInput::EndAudioStream,
        VoiceInput::Context("remember".to_owned()),
    ] {
        session.send(input)?;
    }
    check(
        session.next_event().await == Some(VoiceEvent::UserStoppedSpeaking),
        "activity end",
    )?;
    let Some(VoiceEvent::ToolCalls(calls)) = session.next_event().await else {
        return Err(MockError::Unexpected("tool call"));
    };
    check(
        json!(calls) == json!([{"id":"call-1","name":"look_at_screen","args":{}}]),
        "tool call",
    )?;
    check(
        session.next_event().await == Some(VoiceEvent::InputText("Look".to_owned())),
        "input transcript",
    )?;
    let response = serde_json::from_value(
        json!({"id":"call-1","name":"look_at_screen","response":{"status":"ok"}}),
    )?;
    session.send(VoiceInput::ToolResponses {
        responses: vec![response],
        screenshot: Some(vec![1, 2]),
    })?;
    for (event, name) in [
        (
            VoiceEvent::ToolCallsCancelled(vec!["call-2".to_owned()]),
            "tool cancellation",
        ),
        (VoiceEvent::Interrupted, "interruption"),
        (
            VoiceEvent::OutputText("Hello back".to_owned()),
            "output transcript after cut-off JSON",
        ),
        (VoiceEvent::Searched(vec!["fixture".to_owned()]), "search"),
        (VoiceEvent::Audio(vec![0, 1, 2, 255]), "output PCM"),
        (VoiceEvent::TurnComplete, "turn completion"),
    ] {
        check(session.next_event().await == Some(event), name)?;
    }
    session.close().await;
    check(
        session.next_event().await.is_none() && !session.is_ready(),
        "closed session",
    )
}
