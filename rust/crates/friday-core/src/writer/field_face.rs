use std::time::{Duration, Instant};

use friday_platform::FieldText;

use crate::settings::Settings;

use super::service::WriterService;
use super::types::{
    FIELD_FACE_ENABLED_KEY, FieldFacePhase, FieldFaceSnapshot, UiPoint, UiRect, WriterMode,
    WriterUiSnapshot,
};

impl WriterService {
    pub fn note_typing_key(&self) {
        self.with_state(|s| s.last_key_at = Some(Instant::now()));
    }

    pub fn refresh_field_face(&self, voice: VoiceFaceInput) -> WriterUiSnapshot {
        let focused = self.deps.field.focused().ok().flatten();
        let snap = self.with_state(|s| {
            self.sync_field_face_locked(s, focused.as_ref(), voice);
            s.ui.clone()
        });
        let _sent = self.ui_tx.send(snap.clone());
        snap
    }
}

const TYPING_BOUNCE_WINDOW: Duration = Duration::from_millis(120);
const TYPING_AWAKE_WINDOW: Duration = Duration::from_millis(1500);

#[derive(Debug, Clone, Copy, Default)]
pub struct VoiceFaceInput {
    pub phase: FieldFacePhase,
    pub mic_closed: bool,
    pub mic_level: f32,
    pub out_level: f32,
}

pub fn field_face_enabled(settings: &Settings) -> bool {
    settings.raw_bool(FIELD_FACE_ENABLED_KEY).unwrap_or(true)
}

pub fn compute_field_face(
    settings: &Settings,
    mode: &WriterMode,
    editor_anchor: Option<UiRect>,
    focused: Option<&FieldText>,
    voice: VoiceFaceInput,
    last_key_at: Option<Instant>,
    now: Instant,
) -> FieldFaceSnapshot {
    if !field_face_enabled(settings)
        || matches!(mode, WriterMode::Thinking | WriterMode::Status { .. })
    {
        return FieldFaceSnapshot::default();
    }

    if let WriterMode::Edit {
        listening,
        mic_level,
        ..
    } = mode
    {
        let caret = editor_anchor.map(|bar| UiPoint {
            x: bar.x + 40.0,
            y: bar.y + bar.height / 2.0,
        });
        return FieldFaceSnapshot {
            visible: true,
            anchor: editor_anchor,
            caret,
            phase: if *listening {
                FieldFacePhase::Listening
            } else {
                FieldFacePhase::Idle
            },
            mic_closed: false,
            mic_level: if *listening { *mic_level } else { 0.0 },
            out_level: 0.0,
        };
    }

    let Some(field) = focused else {
        return FieldFaceSnapshot::default();
    };
    if field.secure {
        return FieldFaceSnapshot::default();
    }
    let anchor = field.bounds.map(UiRect::from);
    if let Some(rect) = anchor
        && (rect.width <= 0.0 || rect.height <= 0.0)
    {
        return FieldFaceSnapshot::default();
    }

    let (phase, mic_closed, mic_level, out_level) = if voice.phase != FieldFacePhase::Idle {
        (
            voice.phase,
            voice.mic_closed,
            voice.mic_level,
            voice.out_level,
        )
    } else if let Some(key_at) = last_key_at
        && let Some(elapsed) = now.checked_duration_since(key_at)
        && elapsed < TYPING_AWAKE_WINDOW
    {
        let bounce = if elapsed < TYPING_BOUNCE_WINDOW {
            0.7
        } else {
            0.0
        };
        (FieldFacePhase::Speaking, false, 0.0, bounce)
    } else {
        (FieldFacePhase::Idle, false, 0.0, 0.0)
    };

    let caret = anchor.map(|rect| UiPoint {
        x: rect.x + rect.width.min(180.0),
        y: rect.y + rect.height.min(30.0) / 2.0,
    });

    FieldFaceSnapshot {
        visible: true,
        anchor,
        caret,
        phase,
        mic_closed,
        mic_level,
        out_level,
    }
}
