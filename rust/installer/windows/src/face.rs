use std::f32::consts::PI;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Point2D {
    pub x: f32,
    pub y: f32,
}

impl Point2D {
    pub const ZERO: Self = Self { x: 0.0, y: 0.0 };

    pub const fn new(x: f32, y: f32) -> Self {
        Self { x, y }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EyeShape {
    Open,
    Happy,
    Cross,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct EyePose {
    pub open: f32,
    pub look: Point2D,
    pub shape: EyeShape,
    pub pupil: f32,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FacePose {
    pub left: EyePose,
    pub right: EyePose,
    pub offset: Point2D,
    pub stretch: f32,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum SetupFaceState {
    Waking,
    Idle,
    Installing(f32),
    Finished,
    Failed,
}

pub fn progress_to_look(progress: f32) -> Point2D {
    let clamped = progress.clamp(0.0, 1.0);
    Point2D::new(clamped * 1.6 - 0.8, 0.55)
}

#[derive(Debug, Clone)]
pub struct FaceBrain {
    last_t: f32,
    look_x: f32,
    look_y: f32,
    open: f32,
    wake_start: f32,
    next_blink: f32,
    blink_start: f32,
    rng_state: u64,
}

impl FaceBrain {
    pub const fn new() -> Self {
        Self {
            last_t: 0.0,
            look_x: 0.0,
            look_y: 0.0,
            open: 0.0,
            wake_start: 0.05,
            next_blink: 3.1,
            blink_start: -10.0,
            rng_state: 0x9E37_79B9_7F4A_7C15,
        }
    }

    pub fn static_pose(state: SetupFaceState, cursor: Point2D) -> FacePose {
        let (target, open, shape, pupil, offset_y) = match state {
            SetupFaceState::Waking => (Point2D::ZERO, 0.45, EyeShape::Open, 0.9, -0.5),
            SetupFaceState::Idle => (cursor, 1.06, EyeShape::Open, 1.0, 0.0),
            SetupFaceState::Installing(p) => (progress_to_look(p), 0.92, EyeShape::Open, 0.9, 0.0),
            SetupFaceState::Finished => (Point2D::ZERO, 1.0, EyeShape::Happy, 1.0, -0.6),
            SetupFaceState::Failed => (Point2D::ZERO, 1.0, EyeShape::Cross, 1.0, 0.0),
        };
        let eye = EyePose {
            open,
            look: target,
            shape,
            pupil,
        };
        FacePose {
            left: eye,
            right: eye,
            offset: Point2D::new(0.0, offset_y),
            stretch: 1.0,
        }
    }

    pub fn step(
        &mut self,
        t: f32,
        state: SetupFaceState,
        cursor: Point2D,
        reduced_motion: bool,
    ) -> FacePose {
        if reduced_motion {
            return Self::static_pose(state, cursor);
        }

        let dt = if self.last_t <= 0.0 {
            1.0 / 60.0
        } else {
            (t - self.last_t).clamp(0.001, 0.1)
        };
        self.last_t = t;

        let mut offset_y = 0.0_f32;
        let mut pupil = 1.0_f32;
        let (target, target_open, rate, shape) = match state {
            SetupFaceState::Waking => {
                let target_open = if t < self.wake_start { 0.0 } else { 1.06 };
                (Point2D::ZERO, target_open, 9.0_f32, EyeShape::Open)
            }
            SetupFaceState::Idle => (cursor, 1.06, 13.0_f32, EyeShape::Open),
            SetupFaceState::Installing(p) => {
                pupil = 0.88;
                (progress_to_look(p), 0.92, 12.0_f32, EyeShape::Open)
            }
            SetupFaceState::Finished => {
                offset_y = -(t * 7.0).sin().abs() * 1.4;
                (Point2D::ZERO, 1.0, 12.0_f32, EyeShape::Happy)
            }
            SetupFaceState::Failed => (Point2D::ZERO, 1.0, 12.0_f32, EyeShape::Cross),
        };

        let follow = 1.0 - (-rate * dt).exp();
        self.look_x += (target.x - self.look_x) * follow;
        self.look_y += (target.y - self.look_y) * follow;
        self.open += (target_open - self.open) * (1.0 - (-9.0 * dt).exp());

        let mut open = self.open;
        let wake = t - self.wake_start;
        if (0.0..0.55).contains(&wake) && shape == EyeShape::Open {
            let swell = ((wake / 0.55) * PI).sin();
            open *= 1.0 + 0.3 * swell;
            pupil *= 1.0 - 0.25 * swell;
            offset_y -= swell * 1.4;
        }

        if matches!(state, SetupFaceState::Idle | SetupFaceState::Installing(_))
            && shape == EyeShape::Open
        {
            if t >= self.next_blink {
                self.blink_start = t;
                self.next_blink = t + self.next_rand(2.2, 5.5);
            }
            open *= blink_factor(t - self.blink_start);
        }

        let eye = EyePose {
            open,
            look: Point2D::new(self.look_x, self.look_y),
            shape,
            pupil,
        };
        FacePose {
            left: eye,
            right: eye,
            offset: Point2D::new(0.0, offset_y),
            stretch: 1.0,
        }
    }

    fn next_rand(&mut self, min: f32, max: f32) -> f32 {
        self.rng_state = self
            .rng_state
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        let bits = u32::try_from((self.rng_state >> 40) & 0x00FF_FFFF).unwrap_or(0);
        let unit = f32::from_bits(0x3F80_0000 | (bits & 0x007F_FFFF)) - 1.0;
        min + unit * (max - min)
    }
}

impl Default for FaceBrain {
    fn default() -> Self {
        Self::new()
    }
}

fn blink_factor(elapsed: f32) -> f32 {
    if !(0.0..0.16).contains(&elapsed) {
        return 1.0;
    }
    1.0 - ((elapsed / 0.16) * PI).sin()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn progress_to_look_tracks_left_to_right_and_clamps() {
        let start = progress_to_look(0.0);
        let mid = progress_to_look(0.5);
        let end = progress_to_look(1.0);
        assert!((start.x - (-0.8)).abs() < 1e-5);
        assert!((mid.x - 0.0).abs() < 1e-5);
        assert!((end.x - 0.8).abs() < 1e-5);
        assert!((start.y - 0.55).abs() < 1e-5);
        assert_eq!(progress_to_look(-0.5), start);
        assert_eq!(progress_to_look(2.0), end);
    }

    #[test]
    fn static_pose_reflects_finished_and_failed_shapes() {
        let done = FaceBrain::static_pose(SetupFaceState::Finished, Point2D::ZERO);
        assert_eq!(done.left.shape, EyeShape::Happy);
        let err = FaceBrain::static_pose(SetupFaceState::Failed, Point2D::ZERO);
        assert_eq!(err.left.shape, EyeShape::Cross);
    }

    #[test]
    fn reduced_motion_returns_static_pose() {
        let mut brain = FaceBrain::new();
        let pose = brain.step(1.0, SetupFaceState::Installing(0.25), Point2D::ZERO, true);
        let expected = FaceBrain::static_pose(SetupFaceState::Installing(0.25), Point2D::ZERO);
        assert_eq!(pose, expected);
    }
}
