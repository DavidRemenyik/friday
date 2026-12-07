use super::*;

#[test]
fn default_trigger_is_pause() {
    let trigger = ShortcutTrigger::default();
    assert_eq!(trigger.to_string(), "Pause");
    assert_eq!(trigger.qt_key_code(), Ok(QT_KEY_PAUSE));
}

#[test]
fn parses_modifiers_and_keys_to_qt_codes() {
    let cases = [
        ("Pause", QT_KEY_PAUSE),
        ("F13", QT_KEY_F1 + 12),
        ("Ctrl+Alt+Space", QT_CTRL | QT_ALT | QT_KEY_SPACE),
        ("Meta+Shift+k", QT_META | QT_SHIFT | i32::from(b'K')),
    ];
    for (spec, expected) in cases {
        let parsed = ShortcutTrigger::parse(spec);
        assert_eq!(
            parsed.and_then(ShortcutTrigger::qt_key_code),
            Ok(expected),
            "{spec}"
        );
    }
}

#[test]
fn rejects_invalid_shortcut_specs() {
    for bad in ["", "Ctrl+", "Ctrl+Alt", "F25", "Pause+Ctrl", "UnknownKey"] {
        assert!(ShortcutTrigger::parse(bad).is_err(), "{bad}");
    }
}
