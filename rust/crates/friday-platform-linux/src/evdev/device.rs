use std::fs::{self, File};
use std::io;
use std::mem::MaybeUninit;
use std::os::fd::OwnedFd;
use std::path::{Path, PathBuf};

use friday_platform::PlatformError;
use rustix::fs::inotify::{self, CreateFlags, ReadFlags, WatchFlags};
use rustix::fs::{Mode, OFlags, open};

use super::parse::{EVENT_SIZE, KEY_RIGHTCTRL, capabilities_has_key};
use super::{DeviceSource, WHAT};

const INPUT_DIR: &str = "/dev/input";
const SYS_INPUT_DIR: &str = "/sys/class/input";

pub(super) struct OpenDevice {
    pub(super) path: PathBuf,
    pub(super) file: File,
    pub(super) buf: [u8; EVENT_SIZE],
    pub(super) filled: usize,
}

impl OpenDevice {
    pub(super) fn open(path: PathBuf) -> io::Result<Self> {
        let fd = open(
            &path,
            OFlags::RDONLY | OFlags::NONBLOCK | OFlags::CLOEXEC,
            Mode::empty(),
        )
        .map_err(io::Error::from)?;
        Ok(Self {
            path,
            file: File::from(fd),
            buf: [0u8; EVENT_SIZE],
            filled: 0,
        })
    }
}

pub(super) fn open_initial(
    source: &DeviceSource,
) -> Result<(Vec<OpenDevice>, Option<OwnedFd>), PlatformError> {
    match source {
        DeviceSource::System => open_system_devices(),
        DeviceSource::Paths(paths) => {
            let mut devices = Vec::with_capacity(paths.len());
            for path in paths {
                match OpenDevice::open(path.clone()) {
                    Ok(device) => devices.push(device),
                    Err(error) if error.kind() == io::ErrorKind::PermissionDenied => {
                        return Err(PlatformError::Denied { what: WHAT });
                    }
                    Err(error) => return Err(PlatformError::failed(WHAT, error)),
                }
            }
            Ok((devices, None))
        }
    }
}

fn open_system_devices() -> Result<(Vec<OpenDevice>, Option<OwnedFd>), PlatformError> {
    if !Path::new(INPUT_DIR).is_dir() {
        return Err(PlatformError::unsupported(
            WHAT,
            "/dev/input is not available",
        ));
    }
    let watcher = inotify::init(CreateFlags::NONBLOCK | CreateFlags::CLOEXEC)
        .map_err(|error| PlatformError::failed(WHAT, error))?;
    let _watch = inotify::add_watch(
        &watcher,
        INPUT_DIR,
        WatchFlags::CREATE | WatchFlags::ATTRIB | WatchFlags::DELETE,
    )
    .map_err(|error| PlatformError::failed(WHAT, error))?;

    let entries =
        fs::read_dir(SYS_INPUT_DIR).map_err(|error| PlatformError::failed(WHAT, error))?;
    let mut devices = Vec::new();
    let mut saw_denied = false;
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name_str) = name.to_str() else {
            continue;
        };
        if !is_right_ctrl_keyboard(name_str) {
            continue;
        }
        let dev_path = Path::new(INPUT_DIR).join(name_str);
        match OpenDevice::open(dev_path) {
            Ok(device) => devices.push(device),
            Err(error) if error.kind() == io::ErrorKind::PermissionDenied => saw_denied = true,
            Err(_) => {}
        }
    }
    if devices.is_empty() && saw_denied {
        return Err(PlatformError::Denied { what: WHAT });
    }
    Ok((devices, Some(watcher)))
}

fn is_right_ctrl_keyboard(event_name: &str) -> bool {
    if !event_name.starts_with("event") {
        return false;
    }
    let cap_path = Path::new(SYS_INPUT_DIR)
        .join(event_name)
        .join("device/capabilities/key");
    fs::read_to_string(cap_path)
        .is_ok_and(|bitmap| capabilities_has_key(&bitmap, KEY_RIGHTCTRL, usize::BITS))
}

pub(super) fn handle_hotplug(inotify_fd: &OwnedFd, devices: &mut Vec<OpenDevice>) {
    let mut raw = [MaybeUninit::<u8>::uninit(); 4096];
    let mut reader = inotify::Reader::new(inotify_fd, &mut raw);
    while let Ok(event) = reader.next() {
        let Some(name_cstr) = event.file_name() else {
            continue;
        };
        let Ok(name) = name_cstr.to_str() else {
            continue;
        };
        if !name.starts_with("event") {
            continue;
        }
        let dev_path = Path::new(INPUT_DIR).join(name);
        if event.events().contains(ReadFlags::DELETE) {
            devices.retain(|device| device.path != dev_path);
        } else if (event.events().contains(ReadFlags::CREATE)
            || event.events().contains(ReadFlags::ATTRIB))
            && !devices.iter().any(|device| device.path == dev_path)
            && is_right_ctrl_keyboard(name)
            && let Ok(device) = OpenDevice::open(dev_path)
        {
            devices.push(device);
        }
    }
}
