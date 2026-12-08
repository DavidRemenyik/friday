use std::sync::Arc;

use friday_core::env::{DEFAULT_WAKE_PHRASE, DEFAULT_WRITER_EDIT_RULES, DEFAULT_WRITER_TAP_RULES};
use friday_core::settings::SpeechEngine;
use serde_json::Value;
use tauri::{AppHandle, Manager, State};

use crate::app_state::{AppStateStore, Appearance, EyeAvatar, EyeColor, FaceMood, GlassStyle};
use crate::bridge;

use super::types::{
    AppearanceSnapshot, AppearanceUpdatePayload, VoiceSnapshot, VoiceUpdatePayload,
};
use super::{DashboardState, talk_key_label};

const VOICES: [&str; 6] = ["Aoede", "Kore", "Leda", "Puck", "Charon", "Fenrir"];

pub(crate) fn build_voice_snapshot(dash: &DashboardState) -> VoiceSnapshot {
    let s = &dash.settings;
    VoiceSnapshot {
        voice: s.voice(),
        voices: VOICES.iter().map(|v| (*v).to_owned()).collect(),
        speech_engine: s.speech_engine().as_str().to_owned(),
        wake_word: s.wake_word(),
        wake_phrase: s.wake_phrase(),
        default_wake_phrase: DEFAULT_WAKE_PHRASE.to_owned(),
        meeting_notes: s.meeting_notes(),
        writer_tap_rules: s.writer_tap_rules(),
        writer_edit_rules: s.writer_edit_rules(),
        default_writer_tap_rules: DEFAULT_WRITER_TAP_RULES.to_owned(),
        default_writer_edit_rules: DEFAULT_WRITER_EDIT_RULES.to_owned(),
        talk_key_label: talk_key_label().to_owned(),
    }
}

pub(crate) fn build_appearance_snapshot(dash: &DashboardState) -> AppearanceSnapshot {
    let s = &dash.settings;
    let clarity = s
        .raw_f64("friday.glass.clarity")
        .filter(|v| v.is_finite())
        .map_or(0.5, |v| v.clamp(0.0, 1.0));
    AppearanceSnapshot {
        avatar: s
            .raw_string("friday.face.avatar")
            .unwrap_or_else(|| "classic".to_owned()),
        eye_color: s
            .raw_string("friday.face.color")
            .unwrap_or_else(|| "white".to_owned()),
        mood: s
            .raw_string("friday.face.mood")
            .unwrap_or_else(|| "happy".to_owned()),
        hide_during_video: s.raw_bool("friday.face.hideDuringVideo").unwrap_or(true),
        beside_fields: s.raw_bool("friday.face.besideFields").unwrap_or(true),
        agents_follow_screen: s.raw_bool("friday.agents.followScreen").unwrap_or(true),
        glass_style: s
            .raw_string("friday.glass.style")
            .unwrap_or_else(|| "tinted".to_owned()),
        glass_clarity: clarity,
        appearance: s
            .raw_string("friday.appearance")
            .unwrap_or_else(|| "dark".to_owned()),
    }
}

pub(crate) fn apply_appearance_update(
    dash: &DashboardState,
    payload: &AppearanceUpdatePayload,
    app: Option<&AppHandle>,
) -> Result<AppearanceSnapshot, String> {
    let s = &dash.settings;
    if let Some(ref avatar) = payload.avatar
        && EyeAvatar::parse(avatar).is_some()
    {
        s.set_value("friday.face.avatar", Some(Value::String(avatar.clone())))
            .map_err(|e| e.to_string())?;
    }
    if let Some(ref color) = payload.eye_color
        && EyeColor::parse(color).is_some()
    {
        s.set_value("friday.face.color", Some(Value::String(color.clone())))
            .map_err(|e| e.to_string())?;
    }
    if let Some(ref mood) = payload.mood
        && FaceMood::parse(mood).is_some()
    {
        s.set_value("friday.face.mood", Some(Value::String(mood.clone())))
            .map_err(|e| e.to_string())?;
    }
    if let Some(hide) = payload.hide_during_video {
        s.set_value("friday.face.hideDuringVideo", Some(Value::Bool(hide)))
            .map_err(|e| e.to_string())?;
    }
    if let Some(beside) = payload.beside_fields {
        s.set_value("friday.face.besideFields", Some(Value::Bool(beside)))
            .map_err(|e| e.to_string())?;
    }
    if let Some(follow) = payload.agents_follow_screen {
        s.set_value("friday.agents.followScreen", Some(Value::Bool(follow)))
            .map_err(|e| e.to_string())?;
    }
    if let Some(ref style) = payload.glass_style
        && GlassStyle::parse(style).is_some()
    {
        s.set_value("friday.glass.style", Some(Value::String(style.clone())))
            .map_err(|e| e.to_string())?;
    }
    if let Some(clarity) = payload.glass_clarity
        && clarity.is_finite()
    {
        let clamped = clarity.clamp(0.0, 1.0);
        s.set_value("friday.glass.clarity", Some(Value::from(clamped)))
            .map_err(|e| e.to_string())?;
    }
    if let Some(ref appearance) = payload.appearance
        && Appearance::parse(appearance).is_some()
    {
        s.set_value("friday.appearance", Some(Value::String(appearance.clone())))
            .map_err(|e| e.to_string())?;
    }

    let snap = build_appearance_snapshot(dash);
    if let Some(app_handle) = app
        && let Some(store) = app_handle.try_state::<AppStateStore>()
    {
        let next = store.update(|st| {
            if let Some(a) = EyeAvatar::parse(&snap.avatar) {
                st.face.avatar = a;
            }
            if let Some(c) = EyeColor::parse(&snap.eye_color) {
                st.face.color = c;
            }
            if let Some(m) = FaceMood::parse(&snap.mood) {
                st.face.mood = m;
            }
            if let Some(g) = GlassStyle::parse(&snap.glass_style) {
                st.glass.style = g;
            }
            st.glass.clarity = snap.glass_clarity;
            if let Some(ap) = Appearance::parse(&snap.appearance) {
                st.appearance = ap;
            }
        });
        bridge::emit_state(app_handle, &next);
    }
    Ok(snap)
}

#[tauri::command]
pub(crate) fn dashboard_voice_get(dash: State<'_, Arc<DashboardState>>) -> VoiceSnapshot {
    build_voice_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_voice_update(
    app: AppHandle,
    dash: State<'_, Arc<DashboardState>>,
    payload: VoiceUpdatePayload,
) -> Result<VoiceSnapshot, String> {
    let s = &dash.settings;
    if let Some(ref voice) = payload.voice {
        s.set_voice(voice).map_err(|e| e.to_string())?;
    }
    if let Some(ref engine_raw) = payload.speech_engine
        && let Some(engine) = SpeechEngine::parse(engine_raw)
    {
        s.set_speech_engine(engine).map_err(|e| e.to_string())?;
    }
    if let Some(wake) = payload.wake_word {
        s.set_wake_word(wake).map_err(|e| e.to_string())?;
    }
    if let Some(ref phrase) = payload.wake_phrase {
        s.set_wake_phrase(phrase).map_err(|e| e.to_string())?;
        if let Some(store) = app.try_state::<AppStateStore>() {
            let next_phrase = s.wake_phrase();
            let next = store.update(|st| st.wake_phrase = next_phrase);
            bridge::emit_state(&app, &next);
        }
    }
    if let Some(notes) = payload.meeting_notes {
        s.set_meeting_notes(notes).map_err(|e| e.to_string())?;
    }
    if payload.reset_writer_rules == Some(true) {
        s.set_writer_tap_rules(DEFAULT_WRITER_TAP_RULES)
            .map_err(|e| e.to_string())?;
        s.set_writer_edit_rules(DEFAULT_WRITER_EDIT_RULES)
            .map_err(|e| e.to_string())?;
    } else {
        if let Some(ref tap) = payload.writer_tap_rules {
            s.set_writer_tap_rules(tap).map_err(|e| e.to_string())?;
        }
        if let Some(ref edit) = payload.writer_edit_rules {
            s.set_writer_edit_rules(edit).map_err(|e| e.to_string())?;
        }
    }
    Ok(build_voice_snapshot(&dash))
}

#[tauri::command]
pub(crate) fn dashboard_appearance_get(dash: State<'_, Arc<DashboardState>>) -> AppearanceSnapshot {
    build_appearance_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_appearance_update(
    app: AppHandle,
    dash: State<'_, Arc<DashboardState>>,
    payload: AppearanceUpdatePayload,
) -> Result<AppearanceSnapshot, String> {
    apply_appearance_update(&dash, &payload, Some(&app))
}
