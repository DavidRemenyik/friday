use std::io::{self, Read};
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::mpsc::Sender;
use std::thread::{self, JoinHandle};
use std::time::Instant;

use friday_platform::{Listening, PlatformError, TalkKey, TalkKeyEvent};
use rustix::event::{PollFd, PollFlags, poll};

mod device;
mod parse;
#[cfg(test)]
mod tests;

use device::{OpenDevice, handle_hotplug, open_initial};
use parse::{EVENT_SIZE, RightCtrlState, decode_event};

pub(super) const WHAT: &str = "keyboard device talk key";

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) enum DeviceSource {
    System,
    Paths(Vec<PathBuf>),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EvdevTalkKey {
    source: DeviceSource,
}

impl Default for EvdevTalkKey {
    fn default() -> Self {
        Self::system()
    }
}

impl EvdevTalkKey {
    pub const fn system() -> Self {
        Self {
            source: DeviceSource::System,
        }
    }

    pub const fn from_paths(paths: Vec<PathBuf>) -> Self {
        Self {
            source: DeviceSource::Paths(paths),
        }
    }
}

impl TalkKey for EvdevTalkKey {
    fn listen(&self, events: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError> {
        let (devices, watcher) = open_initial(&self.source)?;
        let (stop, cancelled) =
            UnixStream::pair().map_err(|error| PlatformError::failed(WHAT, error))?;
        let worker = thread::Builder::new()
            .name("friday-evdev-talk-key".into())
            .spawn(move || run_loop(devices, watcher.as_ref(), &cancelled, &events))
            .map_err(|error| PlatformError::failed(WHAT, error))?;
        Ok(Box::new(Listener {
            stop: Some(stop),
            worker: Some(worker),
        }))
    }
}

struct Listener {
    stop: Option<UnixStream>,
    worker: Option<JoinHandle<()>>,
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

fn run_loop(
    mut devices: Vec<OpenDevice>,
    watcher: Option<&OwnedFd>,
    cancelled: &UnixStream,
    sender: &Sender<TalkKeyEvent>,
) {
    let mut state = RightCtrlState::default();
    loop {
        let mut fds = Vec::with_capacity(devices.len() + 2);
        fds.push(PollFd::new(cancelled, PollFlags::IN));
        if let Some(inotify_fd) = watcher {
            fds.push(PollFd::new(inotify_fd, PollFlags::IN));
        }
        for device in &devices {
            fds.push(PollFd::new(&device.file, PollFlags::IN));
        }
        match poll(&mut fds, None) {
            Ok(_) => {}
            Err(rustix::io::Errno::INTR) => continue,
            Err(_) => break,
        }
        let stop_ready = fds.first().is_some_and(|fd| !fd.revents().is_empty());
        if stop_ready {
            break;
        }
        let dev_offset = if watcher.is_some() { 2 } else { 1 };
        let watch_ready = watcher.is_some()
            && fds
                .get(1)
                .is_some_and(|fd| fd.revents().contains(PollFlags::IN));
        let ready_flags: Vec<PollFlags> = fds
            .get(dev_offset..)
            .unwrap_or_default()
            .iter()
            .map(PollFd::revents)
            .collect();
        drop(fds);

        if let Some(inotify_fd) = watcher
            && watch_ready
        {
            handle_hotplug(inotify_fd, &mut devices);
        }

        let mut keep = Vec::with_capacity(devices.len());
        let mut receiver_gone = false;
        for (mut device, flags) in devices.into_iter().zip(ready_flags) {
            if flags.is_empty() {
                keep.push(device);
                continue;
            }
            match drain_device(&mut device, &mut state, sender) {
                Drain::Alive => keep.push(device),
                Drain::Closed => {}
                Drain::ReceiverGone => {
                    receiver_gone = true;
                    break;
                }
            }
        }
        if receiver_gone {
            break;
        }
        devices = keep;
    }
}

enum Drain {
    Alive,
    Closed,
    ReceiverGone,
}

fn drain_device(
    device: &mut OpenDevice,
    state: &mut RightCtrlState,
    sender: &Sender<TalkKeyEvent>,
) -> Drain {
    loop {
        let Some(slice) = device.buf.get_mut(device.filled..) else {
            device.filled = 0;
            continue;
        };
        match device.file.read(slice) {
            Ok(0) => return Drain::Closed,
            Ok(n) => {
                device.filled += n;
                if device.filled == EVENT_SIZE {
                    device.filled = 0;
                    if let Some(edge) = decode_event(&device.buf)
                        && let Some(event) = state.step(edge, Instant::now())
                        && sender.send(event).is_err()
                    {
                        return Drain::ReceiverGone;
                    }
                }
            }
            Err(error) if error.kind() == io::ErrorKind::WouldBlock => return Drain::Alive,
            Err(error) if error.kind() == io::ErrorKind::Interrupted => {}
            Err(_) => return Drain::Closed,
        }
    }
}
