use std::time::Instant;

use friday_platform::TalkKeyEvent;

const TIMEVAL_SIZE: usize = std::mem::size_of::<[isize; 2]>();
pub(super) const EVENT_SIZE: usize = TIMEVAL_SIZE + 8;

const EV_KEY: u16 = 1;
pub(super) const KEY_RIGHTCTRL: u16 = 97;
const VALUE_UP: i32 = 0;
const VALUE_DOWN: i32 = 1;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum RawEdge {
    RightCtrlDown,
    RightCtrlUp,
    OtherKeyDown,
}

pub(super) fn decode_event(record: &[u8; EVENT_SIZE]) -> Option<RawEdge> {
    // Privacy: never store, log, or forward which other key was pressed; every
    // EV_KEY event other than KEY_RIGHTCTRL edges is reduced to one bit here.
    let tail: [u8; 8] = record.get(TIMEVAL_SIZE..EVENT_SIZE)?.try_into().ok()?;
    let event_type = u16::from_ne_bytes([tail[0], tail[1]]);
    if event_type != EV_KEY {
        return None;
    }
    let code = u16::from_ne_bytes([tail[2], tail[3]]);
    let value = i32::from_ne_bytes([tail[4], tail[5], tail[6], tail[7]]);
    match (code, value) {
        (KEY_RIGHTCTRL, VALUE_DOWN) => Some(RawEdge::RightCtrlDown),
        (KEY_RIGHTCTRL, VALUE_UP) => Some(RawEdge::RightCtrlUp),
        (KEY_RIGHTCTRL, _) => None,
        (_, VALUE_DOWN) => Some(RawEdge::OtherKeyDown),
        (_, _) => None,
    }
}

#[derive(Debug, Default)]
pub(super) struct RightCtrlState {
    held: bool,
    other_key_sent: bool,
}

impl RightCtrlState {
    pub(super) fn step(&mut self, edge: RawEdge, now: Instant) -> Option<TalkKeyEvent> {
        match edge {
            RawEdge::RightCtrlDown => {
                if self.held {
                    None
                } else {
                    self.held = true;
                    self.other_key_sent = false;
                    Some(TalkKeyEvent::Down(now))
                }
            }
            RawEdge::RightCtrlUp => {
                if self.held {
                    self.held = false;
                    self.other_key_sent = false;
                    Some(TalkKeyEvent::Up(now))
                } else {
                    None
                }
            }
            RawEdge::OtherKeyDown => {
                if self.held && !self.other_key_sent {
                    self.other_key_sent = true;
                    Some(TalkKeyEvent::OtherKey(now))
                } else {
                    None
                }
            }
        }
    }
}

pub(super) fn capabilities_has_key(bitmap: &str, key_code: u16, word_bits: u32) -> bool {
    if word_bits == 0 || word_bits > 64 {
        return false;
    }
    let Ok(word_bits_usize) = usize::try_from(word_bits) else {
        return false;
    };
    let word_index = usize::from(key_code) / word_bits_usize;
    let bit = u32::from(key_code) % word_bits;
    let Some(word_hex) = bitmap.split_ascii_whitespace().rev().nth(word_index) else {
        return false;
    };
    let Ok(word) = u64::from_str_radix(word_hex, 16) else {
        return false;
    };
    (word & (1u64 << bit)) != 0
}

#[cfg(test)]
pub(super) fn encode_event(event_type: u16, code: u16, value: i32) -> [u8; EVENT_SIZE] {
    let mut bytes = [0u8; EVENT_SIZE];
    let t = event_type.to_ne_bytes();
    let c = code.to_ne_bytes();
    let v = value.to_ne_bytes();
    if let Some(slot) = bytes.get_mut(TIMEVAL_SIZE..EVENT_SIZE) {
        slot.copy_from_slice(&[t[0], t[1], c[0], c[1], v[0], v[1], v[2], v[3]]);
    }
    bytes
}

#[cfg(test)]
mod tests {
    use super::*;

    const KEY_LEFTCTRL: u16 = 29;
    const KEY_A: u16 = 30;
    const KEY_B: u16 = 48;
    const VALUE_REPEAT: i32 = 2;

    fn run_records(records: &[(u16, u16, i32)]) -> Vec<TalkKeyEvent> {
        let now = Instant::now();
        let mut state = RightCtrlState::default();
        let mut out = Vec::new();
        for &(event_type, code, value) in records {
            let raw = encode_event(event_type, code, value);
            if let Some(edge) = decode_event(&raw)
                && let Some(event) = state.step(edge, now)
            {
                out.push(event);
            }
        }
        out
    }

    #[test]
    fn right_ctrl_down_and_up_emit_down_then_up() {
        let events = run_records(&[
            (EV_KEY, KEY_RIGHTCTRL, VALUE_DOWN),
            (EV_KEY, KEY_RIGHTCTRL, VALUE_REPEAT),
            (EV_KEY, KEY_RIGHTCTRL, VALUE_UP),
        ]);
        assert!(matches!(
            events.as_slice(),
            [TalkKeyEvent::Down(_), TalkKeyEvent::Up(_)]
        ));
    }

    #[test]
    fn other_keys_while_held_emit_exactly_one_other_key() {
        let events = run_records(&[
            (EV_KEY, KEY_RIGHTCTRL, VALUE_DOWN),
            (EV_KEY, KEY_A, VALUE_DOWN),
            (EV_KEY, KEY_A, VALUE_UP),
            (EV_KEY, KEY_B, VALUE_DOWN),
            (EV_KEY, KEY_B, VALUE_UP),
            (EV_KEY, KEY_RIGHTCTRL, VALUE_UP),
        ]);
        assert!(matches!(
            events.as_slice(),
            [
                TalkKeyEvent::Down(_),
                TalkKeyEvent::OtherKey(_),
                TalkKeyEvent::Up(_)
            ]
        ));
    }

    #[test]
    fn left_ctrl_and_non_key_events_emit_nothing() {
        let events = run_records(&[
            (0, 0, 0),
            (EV_KEY, KEY_LEFTCTRL, VALUE_DOWN),
            (EV_KEY, KEY_LEFTCTRL, VALUE_UP),
            (EV_KEY, KEY_A, VALUE_DOWN),
        ]);
        assert_eq!(events, []);
    }

    #[test]
    fn parses_sysfs_key_capability_bitmask() {
        assert!(capabilities_has_key("200000000 0", KEY_RIGHTCTRL, 64));
        assert!(!capabilities_has_key("100000000 0", KEY_RIGHTCTRL, 64));
        assert!(capabilities_has_key("2 0 0 0", KEY_RIGHTCTRL, 32));
        assert!(!capabilities_has_key("0", KEY_RIGHTCTRL, 64));
        assert!(!capabilities_has_key("not-hex 0", KEY_RIGHTCTRL, 64));
    }
}
