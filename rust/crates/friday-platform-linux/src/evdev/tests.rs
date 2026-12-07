use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::Command;
use std::sync::mpsc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use friday_platform::{PlatformError, TalkKey, TalkKeyEvent};

use super::EvdevTalkKey;
use super::parse::{KEY_RIGHTCTRL, encode_event};

const EV_KEY: u16 = 1;
const KEY_LEFTCTRL: u16 = 29;
const KEY_A: u16 = 30;
const KEY_B: u16 = 48;

fn temp_dir(label: &str) -> PathBuf {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_nanos());
    let dir = std::env::temp_dir().join(format!(
        "friday-evdev-{label}-{}-{nanos}",
        std::process::id()
    ));
    assert!(fs::create_dir_all(&dir).is_ok());
    dir
}

#[test]
fn fifo_delivers_right_ctrl_and_single_other_key_while_ignoring_left_ctrl() {
    let dir = temp_dir("fifo");
    let fifo = dir.join("event0");
    let status = Command::new("mkfifo").arg(&fifo).status();
    assert!(status.is_ok_and(|s| s.success()));

    let (tx, rx) = mpsc::channel();
    let listening = EvdevTalkKey::from_paths(vec![fifo.clone()]).listen(tx);
    assert!(listening.is_ok());

    let writer = OpenOptions::new().write(true).open(&fifo);
    assert!(writer.is_ok());
    if let Ok(mut writer) = writer {
        let records = [
            encode_event(EV_KEY, KEY_LEFTCTRL, 1),
            encode_event(EV_KEY, KEY_LEFTCTRL, 0),
            encode_event(EV_KEY, KEY_RIGHTCTRL, 1),
            encode_event(EV_KEY, KEY_RIGHTCTRL, 0),
            encode_event(EV_KEY, KEY_RIGHTCTRL, 1),
            encode_event(EV_KEY, KEY_A, 1),
            encode_event(EV_KEY, KEY_A, 0),
            encode_event(EV_KEY, KEY_B, 1),
            encode_event(EV_KEY, KEY_B, 0),
            encode_event(EV_KEY, KEY_RIGHTCTRL, 0),
        ];
        for record in records {
            assert!(writer.write_all(&record).is_ok());
        }
        assert!(writer.flush().is_ok());
    }

    let timeout = Duration::from_secs(2);
    assert!(matches!(
        rx.recv_timeout(timeout),
        Ok(TalkKeyEvent::Down(_))
    ));
    assert!(matches!(rx.recv_timeout(timeout), Ok(TalkKeyEvent::Up(_))));
    assert!(matches!(
        rx.recv_timeout(timeout),
        Ok(TalkKeyEvent::Down(_))
    ));
    assert!(matches!(
        rx.recv_timeout(timeout),
        Ok(TalkKeyEvent::OtherKey(_))
    ));
    assert!(matches!(rx.recv_timeout(timeout), Ok(TalkKeyEvent::Up(_))));
    assert!(rx.recv_timeout(Duration::from_millis(100)).is_err());

    drop(listening);
    assert!(fs::remove_dir_all(&dir).is_ok());
}

#[test]
fn unreadable_device_returns_denied() {
    let dir = temp_dir("denied");
    let path = dir.join("event0");
    assert!(File::create(&path).is_ok());
    assert!(fs::set_permissions(&path, fs::Permissions::from_mode(0o000)).is_ok());

    let (tx, _rx) = mpsc::channel();
    let result = EvdevTalkKey::from_paths(vec![path.clone()]).listen(tx);
    assert!(matches!(result, Err(PlatformError::Denied { .. })));

    assert!(fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).is_ok());
    assert!(fs::remove_dir_all(&dir).is_ok());
}
