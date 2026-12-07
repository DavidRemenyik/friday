use std::sync::mpsc::Sender;
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use friday_platform::{Listening, PlatformError, TalkKey, TalkKeyEvent};
use zbus::MatchRule;
use zbus::blocking::{Connection, MessageIterator, Proxy, connection::Builder};
use zbus::zvariant::OwnedObjectPath;

use crate::shortcut::ShortcutTrigger;

const WHAT: &str = "KDE shortcut talk key";
const SERVICE: &str = "org.kde.kglobalaccel";
const PATH: &str = "/kglobalaccel";
const INTERFACE: &str = "org.kde.KGlobalAccel";
const COMPONENT_INTERFACE: &str = "org.kde.kglobalaccel.Component";
const COMPONENT_UNIQUE: &str = "friday";
const ACTION_UNIQUE: &str = "talk";
const ACTION_ID: [&str; 4] = [COMPONENT_UNIQUE, ACTION_UNIQUE, "Friday", "Talk to Friday"];

const SET_DEFAULT: u32 = 0x1;
const SET_PRESENT: u32 = 0x2;
const NO_AUTOLOADING: u32 = 0x4;

/// KDE Plasma global-shortcut talk-key route backed by `org.kde.KGlobalAccel`.
///
/// This route consumes the shortcut key from other applications (accepted on KDE
/// Plasma, where bare passive right Ctrl is unavailable without reading `/dev/input`)
/// and never emits [`TalkKeyEvent::OtherKey`].
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct KdeShortcutTalkKey {
    trigger: ShortcutTrigger,
    override_saved: bool,
}

impl KdeShortcutTalkKey {
    pub const fn new(trigger: ShortcutTrigger) -> Self {
        Self {
            trigger,
            override_saved: true,
        }
    }

    pub const fn trigger(&self) -> ShortcutTrigger {
        self.trigger
    }
}

impl TalkKey for KdeShortcutTalkKey {
    fn listen(&self, events: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError> {
        let qt_key = self
            .trigger
            .qt_key_code()
            .map_err(|error| PlatformError::failed(WHAT, error))?;
        let bus = Builder::session()
            .map_err(bus_error)?
            .method_timeout(Duration::from_secs(5))
            .build()
            .map_err(bus_error)?;
        let accel = Proxy::new(&bus, SERVICE, PATH, INTERFACE).map_err(bus_error)?;

        accel
            .call::<_, _, ()>("doRegister", &(ACTION_ID.as_slice(),))
            .map_err(bus_error)?;

        let sequence: Vec<(Vec<i32>,)> = vec![(vec![qt_key, 0, 0, 0],)];
        let flags = if self.override_saved {
            SET_PRESENT | NO_AUTOLOADING
        } else {
            SET_PRESENT
        };
        let _: Vec<(Vec<i32>,)> = accel
            .call(
                "setShortcutKeys",
                &(ACTION_ID.as_slice(), &sequence, SET_DEFAULT),
            )
            .map_err(bus_error)?;
        let _: Vec<(Vec<i32>,)> = accel
            .call("setShortcutKeys", &(ACTION_ID.as_slice(), &sequence, flags))
            .map_err(bus_error)?;

        let component_path: OwnedObjectPath = accel
            .call("getComponent", &(COMPONENT_UNIQUE,))
            .map_err(bus_error)?;
        let rule = MatchRule::builder()
            .msg_type(zbus::message::Type::Signal)
            .interface(COMPONENT_INTERFACE)
            .map_err(bus_error)?
            .path(&component_path)
            .map_err(bus_error)?
            .build();
        let messages = MessageIterator::for_match_rule(rule, &bus, None).map_err(bus_error)?;

        let worker = thread::Builder::new()
            .name("friday-kde-talk-key".into())
            .spawn(move || dispatch(messages, &events))
            .map_err(|error| PlatformError::failed(WHAT, error))?;

        Ok(Box::new(Listener {
            bus: Some(bus),
            worker: Some(worker),
        }))
    }
}

struct Listener {
    bus: Option<Connection>,
    worker: Option<JoinHandle<()>>,
}

impl Listening for Listener {}

impl Drop for Listener {
    fn drop(&mut self) {
        if let Some(bus) = self.bus.take() {
            if let Ok(accel) = Proxy::new(&bus, SERVICE, PATH, INTERFACE)
                && let Err(error) = accel.call::<_, _, ()>("setInactive", &(ACTION_ID.as_slice(),))
            {
                eprintln!("friday-platform-linux: failed to deactivate KDE talk shortcut: {error}");
            }
            if let Err(error) = bus.close() {
                eprintln!("friday-platform-linux: failed to close KDE talk-key D-Bus: {error}");
            }
        }
        if let Some(worker) = self.worker.take() {
            drop(worker.join());
        }
    }
}

fn dispatch(messages: MessageIterator, sender: &Sender<TalkKeyEvent>) {
    for message in messages {
        let Ok(message) = message else {
            break;
        };
        let header = message.header();
        let Some(member) = header.member() else {
            continue;
        };
        let kind = match member.as_str() {
            "globalShortcutPressed" => TalkKeyEvent::Down,
            "globalShortcutReleased" => TalkKeyEvent::Up,
            _ => continue,
        };
        let Ok((component, action, _timestamp)) =
            message.body().deserialize::<(String, String, i64)>()
        else {
            continue;
        };
        if component == COMPONENT_UNIQUE
            && action == ACTION_UNIQUE
            && sender.send(kind(Instant::now())).is_err()
        {
            break;
        }
    }
}

fn bus_error(error: zbus::Error) -> PlatformError {
    match error {
        zbus::Error::MethodError(ref name, _, _)
            if matches!(
                name.as_str(),
                "org.freedesktop.DBus.Error.ServiceUnknown"
                    | "org.freedesktop.DBus.Error.NameHasNoOwner"
                    | "org.freedesktop.DBus.Error.UnknownMethod"
            ) =>
        {
            PlatformError::unsupported(WHAT, name.as_str())
        }
        zbus::Error::MethodError(ref name, _, _)
            if name.as_str() == "org.freedesktop.DBus.Error.AccessDenied" =>
        {
            PlatformError::Denied { what: WHAT }
        }
        error => PlatformError::failed(WHAT, error),
    }
}
