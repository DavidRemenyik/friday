use friday_core::log::Log;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum LaunchStatus {
    NotFound,
    NotRegistered,
    Enabled,
}

pub(crate) trait LaunchService {
    fn is_installed(&self) -> bool;
    fn status(&self) -> LaunchStatus;
    fn register(&mut self) -> Result<(), String>;
    fn unregister(&mut self) -> Result<(), String>;
    fn preference(&self) -> bool;
    fn set_preference(&mut self, enabled: bool) -> Result<(), String>;
}

pub(crate) fn sync_on_launch(service: &mut dyn LaunchService) {
    if !service.is_installed() || !service.preference() {
        return;
    }
    match service.status() {
        LaunchStatus::NotRegistered | LaunchStatus::NotFound => match service.register() {
            Ok(()) => Log::write("startup: launch at login registered"),
            Err(err) => Log::write(&format!("startup: launch at login failed: {err}")),
        },
        LaunchStatus::Enabled => {}
    }
}

pub(crate) fn set_enabled(enabled: bool, service: &mut dyn LaunchService) -> Result<(), String> {
    let current = service.status();
    if enabled {
        if current != LaunchStatus::Enabled {
            service.register()?;
        }
    } else if current == LaunchStatus::Enabled {
        service.unregister()?;
    }
    service.set_preference(enabled)
}
