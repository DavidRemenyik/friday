use std::time::{Duration, Instant};

use friday_platform::TalkKeyEvent;

use crate::talk::{Gesture, GestureEvent, Route};

fn check(name: &str, expected: &[GestureEvent], got: &[GestureEvent]) -> bool {
    if got != expected {
        eprintln!("writer gesture {name}: expected {expected:?}, got {got:?}");
    }
    got == expected
}

fn feed(m: &mut Gesture, ev: TalkKeyEvent, r: Route) -> Vec<GestureEvent> {
    m.feed(ev, || r).collect()
}

fn run_tap_and_hold(t0: Instant) -> bool {
    let at = |ms: u64| t0 + Duration::from_millis(ms);
    let cases = [
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Field);
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(50)), Route::Field));
            out.extend(m.tick(at(490)));
            out.extend(m.tick(at(510)));
            check("tap in field", &[GestureEvent::Toggle], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Field);
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(50)), Route::Field));
            out.extend(feed(&mut m, TalkKeyEvent::Down(at(420)), Route::Field));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(470)), Route::Field));
            check("slow double tap", &[GestureEvent::Edit], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Voice);
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(50)), Route::Voice));
            out.extend(feed(&mut m, TalkKeyEvent::Down(at(200)), Route::Voice));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(250)), Route::Voice));
            out.extend(m.tick(at(1000)));
            check("double tap without field", &[], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Field);
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(50)), Route::Field));
            out.extend(feed(&mut m, TalkKeyEvent::Down(at(150)), Route::Field));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(200)), Route::Field));
            check("double tap", &[GestureEvent::Edit], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Field);
            out.extend(m.tick(at(410)));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(1000)), Route::Field));
            check(
                "hold in field",
                &[GestureEvent::HoldStarted, GestureEvent::HoldReleased],
                &out,
            )
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Voice);
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(50)), Route::Voice));
            out.extend(m.tick(at(500)));
            check("tap without field", &[GestureEvent::Toggle], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Conversation);
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(50)), Route::Conversation));
            check("tap in conversation", &[GestureEvent::Toggle], &out)
        },
    ];
    cases.into_iter().all(|ok| ok)
}

fn run_editor_and_chord(t0: Instant) -> bool {
    let at = |ms: u64| t0 + Duration::from_millis(ms);
    let cases = [
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Voice);
            out.extend(feed(&mut m, TalkKeyEvent::OtherKey(at(20)), Route::Voice));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(50)), Route::Voice));
            check("chord", &[], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Field);
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(50)), Route::Field));
            out.extend(feed(&mut m, TalkKeyEvent::OtherKey(at(100)), Route::Field));
            out.extend(m.tick(at(500)));
            check("chord after tap", &[], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Voice);
            out.extend(m.tick(at(410)));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(1000)), Route::Voice));
            check(
                "voice hold",
                &[GestureEvent::HoldStarted, GestureEvent::HoldReleased],
                &out,
            )
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Editor);
            out.extend(m.tick(at(410)));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(1000)), Route::Editor));
            check(
                "editor dictate",
                &[
                    GestureEvent::DictationStarted,
                    GestureEvent::DictationSubmitted,
                ],
                &out,
            )
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Editor);
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(100)), Route::Editor));
            check("editor tap sends", &[GestureEvent::SendEdit], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Voice);
            out.extend(m.tick(at(300)));
            out.extend(feed(&mut m, TalkKeyEvent::OtherKey(at(320)), Route::Voice));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(350)), Route::Voice));
            check("slow chord", &[], &out)
        },
        {
            let mut m = Gesture::default();
            let mut out = feed(&mut m, TalkKeyEvent::Down(at(0)), Route::Voice);
            out.extend(m.tick(at(410)));
            out.extend(feed(&mut m, TalkKeyEvent::OtherKey(at(500)), Route::Voice));
            out.extend(feed(&mut m, TalkKeyEvent::Up(at(1000)), Route::Voice));
            check(
                "chord after hold",
                &[GestureEvent::HoldStarted, GestureEvent::HoldCancelled],
                &out,
            )
        },
    ];
    cases.into_iter().all(|ok| ok)
}

pub fn run_gesture_matrix() -> bool {
    let t0 = Instant::now();
    run_tap_and_hold(t0) && run_editor_and_chord(t0)
}
