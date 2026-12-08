use std::sync::Arc;

use friday_core::selftest::SelftestContext;
use friday_core::settings::Settings;

use crate::app_state::{AgentPhase, AppState};
use crate::launch_at_login::{LaunchService, LaunchStatus, set_enabled, sync_on_launch};

struct FakeLaunchService {
    is_installed: bool,
    status: LaunchStatus,
    registers: usize,
    unregisters: usize,
    fail_unregister: bool,
    settings: Arc<Settings>,
}

impl LaunchService for FakeLaunchService {
    fn is_installed(&self) -> bool {
        self.is_installed
    }

    fn status(&self) -> LaunchStatus {
        self.status
    }

    fn register(&mut self) -> Result<(), String> {
        self.registers += 1;
        self.status = LaunchStatus::Enabled;
        Ok(())
    }

    fn unregister(&mut self) -> Result<(), String> {
        self.unregisters += 1;
        if self.fail_unregister {
            return Err("unregister failed".to_owned());
        }
        self.status = LaunchStatus::NotRegistered;
        Ok(())
    }

    fn preference(&self) -> bool {
        self.settings.launch_at_login()
    }

    fn set_preference(&mut self, enabled: bool) -> Result<(), String> {
        self.settings
            .set_launch_at_login(enabled)
            .map_err(|err| err.to_string())
    }
}

pub(crate) fn run(ctx: &SelftestContext) -> bool {
    let initial = AppState::from_settings(&ctx.settings);
    if initial.phase != AgentPhase::Idle || initial.chat_replying || !initial.chat.is_empty() {
        eprintln!("startup: app state did not start inactive");
        return false;
    }

    let mut svc = FakeLaunchService {
        is_installed: false,
        status: LaunchStatus::NotFound,
        registers: 0,
        unregisters: 0,
        fail_unregister: false,
        settings: Arc::clone(&ctx.settings),
    };

    sync_on_launch(&mut svc);
    if svc.registers != 0 || svc.status != LaunchStatus::NotFound {
        return false;
    }

    svc.is_installed = true;
    sync_on_launch(&mut svc);
    if svc.registers != 1 || svc.status != LaunchStatus::Enabled {
        return false;
    }

    sync_on_launch(&mut svc);
    if svc.registers != 1 {
        return false;
    }

    svc.status = LaunchStatus::NotRegistered;
    sync_on_launch(&mut svc);
    if svc.registers != 2 || svc.status != LaunchStatus::Enabled {
        return false;
    }

    if set_enabled(false, &mut svc).is_err() {
        return false;
    }
    if svc.unregisters != 1
        || svc.status != LaunchStatus::NotRegistered
        || ctx.settings.launch_at_login()
    {
        return false;
    }

    sync_on_launch(&mut svc);
    if svc.registers != 2 || svc.status != LaunchStatus::NotRegistered {
        return false;
    }

    if set_enabled(false, &mut svc).is_err() || svc.unregisters != 1 {
        return false;
    }

    if set_enabled(true, &mut svc).is_err()
        || svc.registers != 3
        || svc.status != LaunchStatus::Enabled
        || !ctx.settings.launch_at_login()
    {
        return false;
    }

    svc.fail_unregister = true;
    if set_enabled(false, &mut svc).is_ok() {
        return false;
    }
    if !ctx.settings.launch_at_login() || svc.status != LaunchStatus::Enabled {
        return false;
    }
    svc.fail_unregister = false;

    set_enabled(false, &mut svc).is_ok()
        && svc.status == LaunchStatus::NotRegistered
        && !ctx.settings.launch_at_login()
}
