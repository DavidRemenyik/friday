use std::time::{Duration, Instant};

use friday_platform::TalkKeyEvent;

const HOLD: Duration = Duration::from_millis(400);
const DOUBLE_GAP: Duration = Duration::from_millis(450);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Route {
    Voice,
    Field,
    Conversation,
    Editor,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GestureEvent {
    Toggle,
    Edit,
    SendEdit,
    HoldStarted,
    HoldReleased,
    HoldCancelled,
    DictationStarted,
    DictationSubmitted,
    DictationDiscarded,
}

#[derive(Debug, Default)]
enum State {
    #[default]
    Idle,
    FirstTap {
        route: Route,
        deadline: Instant,
    },
    Pressed {
        route: Route,
        deadline: Instant,
        second: bool,
    },
    Holding(Route),
    Shortcut,
}

#[derive(Debug, Default)]
pub struct Gesture {
    state: State,
    last_edge: Option<Instant>,
}

impl Gesture {
    pub const fn deadline(&self) -> Option<Instant> {
        match self.state {
            State::FirstTap { deadline, .. } | State::Pressed { deadline, .. } => Some(deadline),
            State::Idle | State::Holding(_) | State::Shortcut => None,
        }
    }

    pub fn tick(&mut self, now: Instant) -> Option<GestureEvent> {
        match self.state {
            State::FirstTap { deadline, .. } if now >= deadline => {
                self.state = State::Idle;
                Some(GestureEvent::Toggle)
            }
            State::Pressed {
                route, deadline, ..
            } if now >= deadline => {
                self.state = State::Holding(route);
                Some(match route {
                    Route::Editor => GestureEvent::DictationStarted,
                    Route::Voice | Route::Field | Route::Conversation => GestureEvent::HoldStarted,
                })
            }
            State::FirstTap { .. }
            | State::Pressed { .. }
            | State::Idle
            | State::Holding(_)
            | State::Shortcut => None,
        }
    }

    pub fn feed<F: FnOnce() -> Route>(
        &mut self,
        edge: TalkKeyEvent,
        route_at_press: F,
    ) -> impl Iterator<Item = GestureEvent> + use<F> {
        let at = match edge {
            TalkKeyEvent::Down(at) | TalkKeyEvent::Up(at) | TalkKeyEvent::OtherKey(at) => at,
        };
        let events = if self.last_edge.is_some_and(|last| at < last) {
            [None, None]
        } else {
            self.last_edge = Some(at);
            match edge {
                TalkKeyEvent::Down(_) => [self.press(at, route_at_press), None],
                TalkKeyEvent::Up(_) => self.release(at),
                TalkKeyEvent::OtherKey(_) => [self.shortcut(), None],
            }
        };
        events.into_iter().flatten()
    }

    fn press(
        &mut self,
        at: Instant,
        route_at_press: impl FnOnce() -> Route,
    ) -> Option<GestureEvent> {
        match self.state {
            State::Pressed { .. } | State::Holding(_) | State::Shortcut => None,
            State::Idle | State::FirstTap { .. } => {
                let due = self.tick(at);
                let route = route_at_press();
                let second =
                    matches!(self.state, State::FirstTap { route: prior, .. } if prior == route);
                self.state = State::Pressed {
                    route,
                    deadline: at + HOLD,
                    second,
                };
                due
            }
        }
    }

    fn release(&mut self, at: Instant) -> [Option<GestureEvent>; 2] {
        let due = if matches!(self.state, State::Pressed { .. }) {
            self.tick(at)
        } else {
            None
        };
        let released = match self.state {
            State::Idle | State::FirstTap { .. } => None,
            State::Shortcut => {
                self.state = State::Idle;
                None
            }
            State::Holding(route) => {
                self.state = State::Idle;
                Some(match route {
                    Route::Editor => GestureEvent::DictationSubmitted,
                    Route::Voice | Route::Field | Route::Conversation => GestureEvent::HoldReleased,
                })
            }
            State::Pressed { route, second, .. } => self.tap(route, second, at),
        };
        [due, released]
    }

    fn tap(&mut self, route: Route, second: bool, at: Instant) -> Option<GestureEvent> {
        self.state = State::Idle;
        match route {
            Route::Editor => Some(GestureEvent::SendEdit),
            Route::Conversation => Some(GestureEvent::Toggle),
            Route::Field if second => Some(GestureEvent::Edit),
            Route::Voice | Route::Field => {
                if !second {
                    self.state = State::FirstTap {
                        route,
                        deadline: at + DOUBLE_GAP,
                    };
                }
                None
            }
        }
    }

    fn shortcut(&mut self) -> Option<GestureEvent> {
        match self.state {
            State::Idle | State::FirstTap { .. } => {
                self.state = State::Idle;
                None
            }
            State::Pressed { .. } | State::Shortcut => {
                self.state = State::Shortcut;
                None
            }
            State::Holding(route) => {
                self.state = State::Shortcut;
                Some(match route {
                    Route::Editor => GestureEvent::DictationDiscarded,
                    Route::Voice | Route::Field | Route::Conversation => {
                        GestureEvent::HoldCancelled
                    }
                })
            }
        }
    }
}
