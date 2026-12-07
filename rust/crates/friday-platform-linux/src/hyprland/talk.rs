use std::io::{self, Read, Write};
use std::net::Shutdown;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::mpsc::Sender;
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use friday_platform::{Listening, PlatformError, TalkKeyEvent};
use rustix::event::{PollFd, PollFlags, poll};
use wayland_client::globals::{GlobalListContents, registry_queue_init};
use wayland_client::protocol::wl_registry;
use wayland_client::{Connection, Dispatch, EventQueue, QueueHandle, delegate_noop};
use wayland_protocols_hyprland::global_shortcuts::v1::client::{
    hyprland_global_shortcut_v1::{Event, HyprlandGlobalShortcutV1},
    hyprland_global_shortcuts_manager_v1::HyprlandGlobalShortcutsManagerV1,
};

const WHAT: &str = "Hyprland talk key";
const BIND_COMMAND: &str = "keyword bindin , Control_R, global, friday:talk";
const UNBIND_COMMAND: &str = "keyword unbind , Control_R";

pub(crate) fn listen(events: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError> {
    let conn = Connection::connect_to_env().map_err(|error| PlatformError::failed(WHAT, error))?;
    let (globals, mut queue) =
        registry_queue_init::<Events>(&conn).map_err(|error| PlatformError::failed(WHAT, error))?;
    let qh = queue.handle();
    let manager: HyprlandGlobalShortcutsManagerV1 = globals
        .bind(&qh, 1..=1, ())
        .map_err(|error| PlatformError::unsupported(WHAT, error.to_string()))?;
    let shortcut = manager.register_shortcut(
        "talk".into(),
        "friday".into(),
        "Friday talk key".into(),
        "Right Ctrl".into(),
        &qh,
        (),
    );
    let mut state = Events {
        sender: events,
        receiver_gone: false,
        _manager: manager,
        _shortcut: shortcut,
    };
    queue
        .roundtrip(&mut state)
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    let rule = RuleGuard::install()?;
    let (stop, cancelled) =
        UnixStream::pair().map_err(|error| PlatformError::failed(WHAT, error))?;
    let worker = thread::Builder::new()
        .name("friday-talk-key".into())
        .spawn(move || dispatch(queue, state, &cancelled))
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    Ok(Box::new(Listener {
        stop: Some(stop),
        worker: Some(worker),
        _rule: rule,
    }))
}

struct RuleGuard {
    socket: PathBuf,
}

impl RuleGuard {
    fn install() -> Result<Self, PlatformError> {
        let socket = control_socket()?;
        let reply = send_ipc(&socket, BIND_COMMAND)?;
        if reply.trim() != "ok" {
            return Err(PlatformError::failed(
                WHAT,
                io::Error::other(format!("Hyprland rejected runtime bind: {}", reply.trim())),
            ));
        }
        Ok(Self { socket })
    }
}

impl Drop for RuleGuard {
    fn drop(&mut self) {
        if let Err(error) = send_ipc(&self.socket, UNBIND_COMMAND) {
            eprintln!("friday-platform-linux: failed to remove Hyprland talk-key bind: {error}");
        }
    }
}

fn control_socket() -> Result<PathBuf, PlatformError> {
    let runtime = std::env::var_os("XDG_RUNTIME_DIR")
        .ok_or_else(|| PlatformError::unsupported(WHAT, "XDG_RUNTIME_DIR is not set"))?;
    let signature = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").ok_or_else(|| {
        PlatformError::unsupported(WHAT, "HYPRLAND_INSTANCE_SIGNATURE is not set")
    })?;
    let mut path = PathBuf::from(runtime);
    path.push("hypr");
    path.push(signature);
    path.push(".socket.sock");
    Ok(path)
}

fn send_ipc(socket: &PathBuf, command: &str) -> Result<String, PlatformError> {
    let mut stream =
        UnixStream::connect(socket).map_err(|error| PlatformError::failed(WHAT, error))?;
    let timeout = Some(Duration::from_secs(2));
    stream
        .set_read_timeout(timeout)
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    stream
        .set_write_timeout(timeout)
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    stream
        .write_all(command.as_bytes())
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    stream
        .shutdown(Shutdown::Write)
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    let mut response = String::new();
    stream
        .read_to_string(&mut response)
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    Ok(response)
}

struct Listener {
    stop: Option<UnixStream>,
    worker: Option<JoinHandle<()>>,
    _rule: RuleGuard,
}

impl Listening for Listener {}

impl Drop for Listener {
    fn drop(&mut self) {
        drop(self.stop.take());
        if let Some(worker) = self.worker.take() {
            drop(worker.join());
        }
    }
}

fn dispatch(mut queue: EventQueue<Events>, mut state: Events, cancelled: &UnixStream) {
    while !state.receiver_gone {
        if queue.dispatch_pending(&mut state).is_err() {
            break;
        }
        let Some(read) = queue.prepare_read() else {
            continue;
        };
        let wayland_fd = read.connection_fd();
        let mut fds = [
            PollFd::new(&wayland_fd, PollFlags::IN),
            PollFd::new(cancelled, PollFlags::IN),
        ];
        match poll(&mut fds, None) {
            Ok(_) => {}
            Err(rustix::io::Errno::INTR) => continue,
            Err(_) => break,
        }
        let [wayland, stop] = fds;
        if !stop.revents().is_empty()
            || !wayland.revents().contains(PollFlags::IN)
            || read.read().is_err()
        {
            break;
        }
    }
}

struct Events {
    sender: Sender<TalkKeyEvent>,
    receiver_gone: bool,
    _manager: HyprlandGlobalShortcutsManagerV1,
    _shortcut: HyprlandGlobalShortcutV1,
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for Events {
    fn event(
        _: &mut Self,
        _: &wl_registry::WlRegistry,
        _: wl_registry::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

delegate_noop!(Events: ignore HyprlandGlobalShortcutsManagerV1);

impl Dispatch<HyprlandGlobalShortcutV1, ()> for Events {
    fn event(
        state: &mut Self,
        _: &HyprlandGlobalShortcutV1,
        event: Event,
        (): &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let now = Instant::now();
        let event = match event {
            Event::Pressed { .. } => TalkKeyEvent::Down(now),
            Event::Released { .. } => TalkKeyEvent::Up(now),
            _ => return,
        };
        state.receiver_gone = state.sender.send(event).is_err();
    }
}
