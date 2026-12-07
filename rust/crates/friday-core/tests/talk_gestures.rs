use std::time::{Duration, Instant};

use friday_core::talk::{Gesture, GestureEvent as Event, Route};
use friday_platform::TalkKeyEvent::{Down, OtherKey, Up};

fn clock() -> impl Fn(u64) -> Instant {
    let start = Instant::now();
    move |ms| start + Duration::from_millis(ms)
}

#[test]
fn release_on_or_after_hold_threshold_emits_start_and_release_even_without_tick() {
    for (duration, expected) in [
        (399, &[][..]),
        (400, &[Event::HoldStarted, Event::HoldReleased]),
        (401, &[Event::HoldStarted, Event::HoldReleased]),
        (1_500, &[Event::HoldStarted, Event::HoldReleased]),
    ] {
        let at = clock();
        let mut machine = Gesture::default();
        assert_eq!(machine.feed(Down(at(0)), || Route::Voice).next(), None);
        assert_eq!(
            machine
                .feed(Up(at(duration)), || Route::Voice)
                .collect::<Vec<_>>(),
            expected,
            "duration {duration}"
        );
    }
}

#[test]
fn double_window_is_measured_to_second_down_and_excludes_the_deadline() {
    for (second_down, on_down, on_up) in [
        (499, None, Some(Event::Edit)),
        (500, Some(Event::Toggle), None),
        (501, Some(Event::Toggle), None),
    ] {
        let at = clock();
        let mut machine = Gesture::default();
        for edge in [Down(at(0)), Up(at(50))] {
            assert_eq!(machine.feed(edge, || Route::Field).next(), None);
        }
        assert_eq!(
            machine.feed(Down(at(second_down)), || Route::Field).next(),
            on_down
        );
        assert_eq!(
            machine
                .feed(Up(at(second_down + 200)), || Route::Field)
                .next(),
            on_up
        );
    }
}

#[test]
fn deadlines_track_pressed_pending_holding_and_cancelled_states() {
    let at = clock();
    let mut machine = Gesture::default();
    assert_eq!(machine.deadline(), None);
    assert_eq!(machine.feed(Down(at(0)), || Route::Voice).next(), None);
    assert_eq!(machine.deadline(), Some(at(400)));
    assert_eq!(machine.feed(Up(at(100)), || Route::Voice).next(), None);
    assert_eq!(machine.deadline(), Some(at(550)));
    assert_eq!(machine.tick(at(549)), None);
    assert_eq!(machine.tick(at(550)), Some(Event::Toggle));
    assert_eq!(machine.deadline(), None);
    assert_eq!(machine.feed(Down(at(600)), || Route::Voice).next(), None);
    assert_eq!(machine.tick(at(999)), None);
    assert_eq!(machine.tick(at(1_000)), Some(Event::HoldStarted));
    assert_eq!(machine.deadline(), None);
    assert_eq!(
        machine.feed(OtherKey(at(1_020)), || Route::Voice).next(),
        Some(Event::HoldCancelled)
    );
    assert_eq!(machine.deadline(), None);
    assert_eq!(machine.feed(Up(at(1_040)), || Route::Voice).next(), None);
}

#[test]
fn shortcut_prevents_tap_while_down_or_while_waiting_for_a_second_press() {
    for (up, chord) in [(100, 50), (50, 100)] {
        let at = clock();
        let mut machine = Gesture::default();
        let [middle, last] = if up < chord {
            [Up(at(up)), OtherKey(at(chord))]
        } else {
            [OtherKey(at(chord)), Up(at(up))]
        };
        for edge in [Down(at(0)), middle, last] {
            assert_eq!(machine.feed(edge, || Route::Field).next(), None);
        }
        assert_eq!(machine.tick(at(1_000)), None);
    }
}

#[test]
fn autorepeat_and_stale_edges_cannot_move_a_hold_or_release_it_early() {
    let at = clock();
    let mut machine = Gesture::default();
    for edge in [Down(at(30)), Down(at(80)), Up(at(10)), OtherKey(at(5))] {
        assert_eq!(machine.feed(edge, || Route::Voice).next(), None);
    }
    assert_eq!(machine.deadline(), Some(at(430)));
    assert_eq!(machine.tick(at(430)), Some(Event::HoldStarted));
    assert_eq!(
        machine
            .feed(Up(at(900)), || Route::Voice)
            .collect::<Vec<_>>(),
        [Event::HoldReleased]
    );
}

#[test]
fn plain_voice_double_tap_is_suppressed_but_active_conversation_tap_toggles_immediately() {
    let at = clock();
    let mut machine = Gesture::default();
    for edge in [Down(at(0)), Up(at(50)), Down(at(100)), Up(at(150))] {
        assert_eq!(machine.feed(edge, || Route::Voice).next(), None);
    }
    assert_eq!(machine.tick(at(700)), None);
    assert_eq!(
        machine.feed(Down(at(710)), || Route::Conversation).next(),
        None
    );
    assert_eq!(
        machine.feed(Up(at(720)), || Route::Conversation).next(),
        Some(Event::Toggle)
    );
}

#[test]
fn editor_tap_sends_but_editor_hold_submits_or_discards_dictation() {
    for (duration, cancel, expected) in [
        (399, false, &[Event::SendEdit][..]),
        (
            400,
            false,
            &[Event::DictationStarted, Event::DictationSubmitted],
        ),
        (
            401,
            false,
            &[Event::DictationStarted, Event::DictationSubmitted],
        ),
        (
            600,
            true,
            &[Event::DictationStarted, Event::DictationDiscarded],
        ),
    ] {
        let at = clock();
        let mut machine = Gesture::default();
        let mut events = machine
            .feed(Down(at(0)), || Route::Editor)
            .collect::<Vec<_>>();
        if cancel {
            events.extend(machine.tick(at(400)));
            events.extend(machine.feed(OtherKey(at(450)), || Route::Editor));
        }
        events.extend(machine.feed(Up(at(duration)), || Route::Editor));
        assert_eq!(events, expected);
    }
}
