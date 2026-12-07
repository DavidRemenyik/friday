use crate::cli::QaState;
use crate::face::{Point2D, SetupFaceState};

pub const LOGICAL_WIDTH: f32 = 440.0;
pub const LOGICAL_HEIGHT: f32 = 320.0;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RectF {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl RectF {
    pub const fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self { x, y, w, h }
    }

    pub fn contains(self, p: Point2D) -> bool {
        p.x >= self.x && p.x <= self.x + self.w && p.y >= self.y && p.y <= self.y + self.h
    }
}

pub const CLOSE_BUTTON_RECT: RectF = RectF::new(LOGICAL_WIDTH - 40.0, 12.0, 28.0, 28.0);
pub const PRIMARY_BUTTON_RECT: RectF =
    RectF::new((LOGICAL_WIDTH - 184.0) * 0.5, 224.0, 184.0, 42.0);
pub const PROGRESS_BAR_RECT: RectF = RectF::new(64.0, 240.0, LOGICAL_WIDTH - 128.0, 6.0);
pub const FACE_RECT: RectF = RectF::new((LOGICAL_WIDTH - 160.0) * 0.5, 42.0, 160.0, 108.0);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FocusTarget {
    Primary,
    Close,
}

#[derive(Debug, Clone, PartialEq)]
pub enum UiPhase {
    Waking,
    Idle { is_upgrade: bool },
    Installing { progress: f32, status: String },
    Finished { status: String },
    Failed { reason: String },
}

#[derive(Debug, Clone)]
pub struct UiModel {
    pub phase: UiPhase,
    pub focus: FocusTarget,
    pub keyboard_focus_visible: bool,
    pub hovered: Option<FocusTarget>,
    pub cursor_norm: Point2D,
    pub reduced_motion: bool,
    pub qa_locked: bool,
}

impl UiModel {
    pub fn new(is_upgrade: bool, reduced_motion: bool, qa_state: Option<QaState>) -> Self {
        let (phase, qa_locked) = match qa_state {
            Some(QaState::Waking) => (UiPhase::Waking, true),
            Some(QaState::Idle) => (UiPhase::Idle { is_upgrade }, true),
            Some(QaState::Installing(p)) => {
                let status = if p < 0.5 {
                    String::from("Checking WebView2...")
                } else {
                    String::from("Copying Friday...")
                };
                (
                    UiPhase::Installing {
                        progress: p,
                        status,
                    },
                    true,
                )
            }
            Some(QaState::Finished) => (
                UiPhase::Finished {
                    status: String::from("Friday is ready"),
                },
                true,
            ),
            Some(QaState::Failed) => (
                UiPhase::Failed {
                    reason: String::from("Could not verify the WebView2 installer signature."),
                },
                true,
            ),
            None => (
                if reduced_motion {
                    UiPhase::Idle { is_upgrade }
                } else {
                    UiPhase::Waking
                },
                false,
            ),
        };

        Self {
            phase,
            focus: FocusTarget::Primary,
            keyboard_focus_visible: false,
            hovered: None,
            cursor_norm: Point2D::ZERO,
            reduced_motion,
            qa_locked,
        }
    }

    pub const fn face_state(&self) -> SetupFaceState {
        match self.phase {
            UiPhase::Waking => SetupFaceState::Waking,
            UiPhase::Idle { .. } => SetupFaceState::Idle,
            UiPhase::Installing { progress, .. } => SetupFaceState::Installing(progress),
            UiPhase::Finished { .. } => SetupFaceState::Finished,
            UiPhase::Failed { .. } => SetupFaceState::Failed,
        }
    }

    pub const fn has_primary_button(&self) -> bool {
        matches!(self.phase, UiPhase::Idle { .. } | UiPhase::Failed { .. })
    }

    pub const fn primary_label(&self) -> &'static str {
        match self.phase {
            UiPhase::Idle { is_upgrade: true } => "Update Friday",
            UiPhase::Idle { is_upgrade: false } => "Install Friday",
            UiPhase::Failed { .. } => "Retry",
            UiPhase::Waking | UiPhase::Installing { .. } | UiPhase::Finished { .. } => "",
        }
    }

    pub const fn can_close(&self) -> bool {
        !matches!(self.phase, UiPhase::Installing { .. }) || self.qa_locked
    }

    pub fn update_pointer(&mut self, logical: Point2D) {
        self.hovered = if self.can_close() && CLOSE_BUTTON_RECT.contains(logical) {
            Some(FocusTarget::Close)
        } else if self.has_primary_button() && PRIMARY_BUTTON_RECT.contains(logical) {
            Some(FocusTarget::Primary)
        } else {
            None
        };

        let cx = FACE_RECT.x + FACE_RECT.w * 0.5;
        let cy = FACE_RECT.y + FACE_RECT.h * 0.5;
        let nx = ((logical.x - cx) / 170.0).clamp(-1.0, 1.0);
        let ny = ((logical.y - cy) / 140.0).clamp(-1.0, 1.0);
        self.cursor_norm = Point2D::new(nx, ny);
    }

    pub fn cycle_focus(&mut self) {
        self.keyboard_focus_visible = true;
        if self.has_primary_button() {
            self.focus = match self.focus {
                FocusTarget::Primary => FocusTarget::Close,
                FocusTarget::Close => FocusTarget::Primary,
            };
        } else {
            self.focus = FocusTarget::Close;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn focus_cycles_between_primary_and_close_when_button_visible() {
        let mut ui = UiModel::new(false, true, None);
        assert_eq!(ui.focus, FocusTarget::Primary);
        ui.cycle_focus();
        assert_eq!(ui.focus, FocusTarget::Close);
        assert!(ui.keyboard_focus_visible);
        ui.cycle_focus();
        assert_eq!(ui.focus, FocusTarget::Primary);
    }

    #[test]
    fn installing_blocks_close_unless_qa_locked() {
        let mut live = UiModel::new(false, true, None);
        live.phase = UiPhase::Installing {
            progress: 0.4,
            status: String::from("Copying Friday..."),
        };
        assert!(!live.can_close());

        let qa = UiModel::new(false, false, Some(QaState::Installing(0.4)));
        assert!(qa.can_close());
    }
}
