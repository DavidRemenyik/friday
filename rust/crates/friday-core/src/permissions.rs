use serde_json::{Value, json};

use crate::account::permissions::ensure_owner_only;
use crate::agent::without_screen;
use crate::home::FridayHome;
use crate::voice::ToolResponse;

pub const AUTO_RESTART_COOLDOWN_SECS: f64 = 60.0;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum PermissionKind {
    Microphone,
    Screen,
    Accessibility,
}

impl PermissionKind {
    pub const ALL: [Self; 3] = [Self::Microphone, Self::Screen, Self::Accessibility];

    pub const fn title(self) -> &'static str {
        match self {
            Self::Microphone => "Microphone",
            Self::Screen => "Screen Recording",
            Self::Accessibility => "Accessibility",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PermissionState {
    Granted,
    Restart,
    Missing,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScreenProbe {
    Granted,
    EmptyDisplays,
    Failed,
}

pub const fn resolve_screen_state(
    sck: ScreenProbe,
    preflight: bool,
    window_titles_visible: bool,
    screen_available: bool,
) -> Option<PermissionState> {
    if !screen_available {
        return None;
    }
    if matches!(sck, ScreenProbe::EmptyDisplays) && preflight {
        return None;
    }
    let sck_works = matches!(sck, ScreenProbe::Granted);
    if sck_works && preflight {
        return Some(PermissionState::Granted);
    }
    if sck_works || preflight || window_titles_visible {
        return Some(PermissionState::Restart);
    }
    Some(PermissionState::Missing)
}

pub fn should_auto_restart(now_secs: f64, last_restart_secs: Option<f64>) -> bool {
    match last_restart_secs {
        None => true,
        Some(last) => (now_secs - last) >= AUTO_RESTART_COOLDOWN_SECS,
    }
}

pub fn selftest(home: &FridayHome) -> bool {
    let matrix = resolve_screen_state(ScreenProbe::Granted, true, false, true)
        == Some(PermissionState::Granted)
        && resolve_screen_state(ScreenProbe::Failed, true, false, true)
            == Some(PermissionState::Restart)
        && resolve_screen_state(ScreenProbe::Failed, false, true, true)
            == Some(PermissionState::Restart)
        && resolve_screen_state(ScreenProbe::Granted, false, false, true)
            == Some(PermissionState::Restart)
        && resolve_screen_state(ScreenProbe::Failed, false, false, true)
            == Some(PermissionState::Missing)
        && resolve_screen_state(ScreenProbe::EmptyDisplays, true, false, true).is_none()
        && resolve_screen_state(ScreenProbe::EmptyDisplays, false, false, true)
            == Some(PermissionState::Missing)
        && resolve_screen_state(ScreenProbe::Failed, true, false, false).is_none();

    let now = 1_000.0;
    let restart_guard = should_auto_restart(now, None)
        && !should_auto_restart(now, Some(now - 10.0))
        && should_auto_restart(now, Some(now - 61.0));

    let make_resp = |id: &str, name: &str| -> ToolResponse {
        let mut map = serde_json::Map::new();
        map.insert("id".to_owned(), json!(id));
        map.insert("name".to_owned(), json!(name));
        map.insert("response".to_owned(), json!({ "status": "ok" }));
        map
    };
    let mut blind = vec![make_resp("1", "click"), make_resp("2", "look_at_screen")];
    without_screen(&mut blind);
    let told = blind.last().is_some_and(|r| {
        r.get("response")
            .and_then(|v| v.get("status"))
            .and_then(Value::as_str)
            == Some("error")
            && r.get("response").and_then(|v| v.get("screen")).is_some()
    }) && blind.first().is_some_and(|r| {
        r.get("response")
            .and_then(|v| v.get("status"))
            .and_then(Value::as_str)
            == Some("ok")
    });
    let mut action_only = vec![make_resp("1", "click")];
    without_screen(&mut action_only);
    let kept = action_only.last().is_some_and(|r| {
        r.get("response")
            .and_then(|v| v.get("status"))
            .and_then(Value::as_str)
            == Some("ok")
            && r.get("response").and_then(|v| v.get("screen")).is_some()
    });

    let account_file = home.join("permissions-account-check.json");
    let account_ok = std::fs::write(&account_file, b"{\"email\":\"test@example.invalid\"}")
        .and_then(|()| ensure_owner_only(&account_file))
        .and_then(|()| std::fs::remove_file(&account_file))
        .is_ok();

    matrix && restart_guard && told && kept && account_ok
}
