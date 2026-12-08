use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[cfg_attr(
    not(test),
    expect(
        dead_code,
        reason = "shared dismissal predicate exercised by unit tests and event hooks"
    )
)]
pub(crate) enum InputKind {
    MouseDown,
    ScrollWheel,
    Other,
}

#[cfg_attr(
    not(test),
    expect(
        dead_code,
        reason = "shared dismissal predicate exercised by unit tests and event hooks"
    )
)]
pub(crate) fn should_dismiss_input(
    kind: InputKind,
    own_process: bool,
    momentum: bool,
    delta_x: f64,
    delta_y: f64,
) -> bool {
    if own_process {
        return false;
    }
    match kind {
        InputKind::MouseDown => true,
        InputKind::ScrollWheel => !momentum && (delta_x.abs() > 0.0 || delta_y.abs() > 0.0),
        InputKind::Other => false,
    }
}

#[derive(Debug, Clone, Serialize)]
pub(crate) struct BrightnessPayload {
    pub(crate) cols: u32,
    pub(crate) rows: u32,
    pub(crate) values: Vec<u8>,
}

#[derive(Debug, Clone, Serialize)]
pub(crate) struct BeginPayload {
    pub(crate) w: u32,
    pub(crate) h: u32,
    pub(crate) ink: String,
    pub(crate) spoken: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(crate) brightness: Option<BrightnessPayload>,
}

#[derive(Debug, Deserialize)]
pub(crate) struct LinesEvent {
    pub(crate) lines: Vec<String>,
}

#[derive(Debug, Deserialize)]
pub(crate) struct DoneEvent {
    pub(crate) errors: Vec<String>,
}

#[derive(Debug, Deserialize)]
pub(crate) struct LogEvent {
    pub(crate) text: String,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dismiss_ignores_own_process_and_momentum_or_zero_scrolls() {
        assert!(!should_dismiss_input(
            InputKind::MouseDown,
            true,
            false,
            0.0,
            0.0
        ));
        assert!(should_dismiss_input(
            InputKind::MouseDown,
            false,
            false,
            0.0,
            0.0
        ));
        assert!(!should_dismiss_input(
            InputKind::ScrollWheel,
            false,
            true,
            0.0,
            12.0
        ));
        assert!(!should_dismiss_input(
            InputKind::ScrollWheel,
            false,
            false,
            0.0,
            0.0
        ));
        assert!(!should_dismiss_input(
            InputKind::Other,
            false,
            false,
            0.0,
            0.0
        ));
        assert!(should_dismiss_input(
            InputKind::ScrollWheel,
            false,
            false,
            0.0,
            -5.0
        ));
    }
}
