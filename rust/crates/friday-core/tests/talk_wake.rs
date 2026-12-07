use std::collections::BTreeMap;
use std::error::Error;
use std::iter::repeat_n;

use friday_core::talk::{PhrasePosition as Position, WakeListener, WakePhrase};
use friday_core::{FridayHome, Settings};

#[test]
fn matches_only_whole_consecutive_words_and_distinguishes_the_end() {
    let phrase = WakePhrase::new("Hey Friday");
    for (text, expected) in [
        ("hEy, FRIDAY!", Some(Position::Trailing)),
        (
            "Well, HEY—FRIDAY; open the mail",
            Some(Position::FollowedByWords),
        ),
        ("they Friday", None),
        ("Hey Fridays", None),
        ("Hey great Friday", None),
        ("on Friday", None),
    ] {
        assert_eq!(phrase.find(text), expected, "{text}");
    }
    assert_eq!(WakePhrase::new("...").find("Hey Friday"), None);
}

#[test]
fn growing_partial_transcript_wakes_once_even_if_revised_or_repeated() {
    let mut wake = WakeListener::new(WakePhrase::new("Hey Friday"));
    let updates = [
        "Hey",
        "Hey Fri",
        "Hey Friday",
        "Hey Friday, can you",
        "Hey",
        "Hey Friday, can you help",
    ];
    let positions = updates.map(|text| wake.observe(text.to_owned()).map(|result| result.position));
    assert_eq!(
        positions,
        [None, None, Some(Position::Trailing), None, None, None]
    );
}

#[test]
fn settings_select_the_phrase_and_disabled_wake_does_not_create_a_listener()
-> Result<(), Box<dyn Error>> {
    let scratch = tempfile::tempdir()?;
    let home = FridayHome::resolve_with(scratch.path().to_str(), None)?;
    let settings = Settings::load(&home, BTreeMap::new())?;
    assert_eq!(
        WakePhrase::from_settings(&settings).find("hey friday"),
        Some(Position::Trailing)
    );
    settings.set_wake_phrase("  Hello Computer  ")?;
    let phrase = WakePhrase::from_settings(&settings);
    assert_eq!(phrase.find("hey friday"), None);
    assert_eq!(
        phrase.find("HELLO COMPUTER, open my mail"),
        Some(Position::FollowedByWords)
    );
    settings.set_wake_word(false)?;
    assert!(WakeListener::from_settings(&settings).is_none());
    Ok(())
}

#[test]
fn handoff_retains_the_latest_two_and_a_half_seconds_in_order() -> Result<(), Box<dyn Error>> {
    let mut wake = WakeListener::new(WakePhrase::new("Hey Friday"));
    wake.buffer_frame(&vec![0.0; 31_000]);
    wake.buffer_frame(&vec![0.5; 10_000]);
    let heard = wake
        .observe("Hey Friday, read my mail".to_owned())
        .ok_or("missed wake")?;
    let expected = repeat_n(0.0, 30_000).chain(repeat_n(0.5, 10_000));
    assert_eq!(heard.preroll.len(), 40_000);
    assert!(
        heard
            .preroll
            .into_iter()
            .zip(expected)
            .all(|(got, wanted)| got.to_bits() == f32::to_bits(wanted))
    );
    Ok(())
}
