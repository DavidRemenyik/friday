use std::time::Duration;

use friday_platform::{ActivitySource, ForegroundSnapshot, PlatformError, SessionActivity};
use zbus::blocking::{Connection, Proxy, connection::Builder};

use crate::Desktop;
use crate::activity_atspi::{STATE_ACTIVE, find_atspi_frame, walk_atspi_frame};
use crate::atspi_windows::{ACCESSIBLE, accessibility_bus, proxy};
use crate::hyprland;

pub(super) struct LinuxActivity {
    desktop: Desktop,
}

impl LinuxActivity {
    pub(super) const fn new(desktop: Desktop) -> Self {
        Self { desktop }
    }
}

impl ActivitySource for LinuxActivity {
    fn session(&self) -> SessionActivity {
        let (locked, idle_seconds) = screensaver_status();
        SessionActivity {
            unlocked: !locked,
            idle_seconds,
            display_kept_awake: false,
        }
    }

    fn foreground(&self) -> Result<Option<ForegroundSnapshot>, PlatformError> {
        match self.desktop {
            Desktop::Hyprland => hyprland_foreground(),
            Desktop::Kde => atspi_foreground(),
        }
    }
}

fn screensaver_status() -> (bool, Option<f64>) {
    let Ok(conn) =
        Builder::session().and_then(|b| b.method_timeout(Duration::from_millis(400)).build())
    else {
        return (false, None);
    };
    let Ok(ss) = Proxy::new(
        &conn,
        "org.freedesktop.ScreenSaver",
        "/org/freedesktop/ScreenSaver",
        "org.freedesktop.ScreenSaver",
    ) else {
        return (false, None);
    };
    let active: bool = ss.call("GetActive", &()).unwrap_or(false);
    let idle = ss
        .call::<_, _, u32>("GetSessionIdleTime", &())
        .ok()
        .map(|ms| f64::from(ms) / 1000.0);
    (active, idle)
}

fn hyprland_active() -> Result<Option<(String, String, String, u32)>, PlatformError> {
    let out = hyprland::run(
        hyprland::timed("hyprctl").args(["-j", "activewindow"]),
        "Hyprland active window",
    )?;
    let val: serde_json::Value = serde_json::from_slice(&out.stdout)
        .map_err(|err| PlatformError::failed("Hyprland active window", err))?;
    let address = val
        .get("address")
        .and_then(serde_json::Value::as_str)
        .unwrap_or("")
        .to_owned();
    if address.is_empty() {
        return Ok(None);
    }
    let class = val
        .get("class")
        .and_then(serde_json::Value::as_str)
        .filter(|s| !s.is_empty())
        .or_else(|| val.get("initialClass").and_then(serde_json::Value::as_str))
        .unwrap_or("")
        .to_owned();
    let title = val
        .get("title")
        .and_then(serde_json::Value::as_str)
        .unwrap_or("")
        .to_owned();
    let pid = val
        .get("pid")
        .and_then(serde_json::Value::as_u64)
        .and_then(|p| u32::try_from(p).ok())
        .unwrap_or(0);
    Ok(Some((address, class, title, pid)))
}

fn hyprland_foreground() -> Result<Option<ForegroundSnapshot>, PlatformError> {
    let Some((address, class, title, pid)) = hyprland_active()? else {
        return Ok(None);
    };
    let mut extracted = crate::activity_atspi::ExtractedTree::default();
    if let Ok(bus) = accessibility_bus()
        && let Some((app_name, frame)) = find_atspi_frame(&bus, Some(&class), Some(&title))
    {
        extracted = walk_atspi_frame(&bus, frame, &app_name);
    }
    let Some((after_addr, _, after_title, after_pid)) = hyprland_active()? else {
        return Ok(None);
    };
    if after_addr != address || after_pid != pid || after_title != title {
        return Ok(None);
    }
    Ok(Some(ForegroundSnapshot {
        app_id: class.to_ascii_lowercase(),
        app_name: class,
        pid,
        window_id: address,
        title,
        url: extracted.url,
        content: extracted.content,
        focus_role: extracted.focus_role,
        focus_label: extracted.focus_label,
        focus_secure: extracted.focus_secure,
        is_private: extracted.is_private,
    }))
}

fn atspi_foreground() -> Result<Option<ForegroundSnapshot>, PlatformError> {
    let bus = accessibility_bus()?;
    let Some((app_name, frame)) = find_atspi_frame(&bus, None, None) else {
        return Ok(None);
    };
    let title: String = proxy(&bus, &frame, ACCESSIBLE)?
        .get_property("Name")
        .unwrap_or_default();
    let window_id = format!("{}:{}", frame.0, frame.1.as_str());
    let extracted = walk_atspi_frame(&bus, frame.clone(), &app_name);
    let still_active = proxy(&bus, &frame, ACCESSIBLE)
        .ok()
        .and_then(|n| n.call::<_, _, Vec<u32>>("GetState", &()).ok())
        .is_some_and(|st| st.first().is_some_and(|s| s & STATE_ACTIVE != 0));
    let after_title: String = proxy(&bus, &frame, ACCESSIBLE)
        .ok()
        .and_then(|n| n.get_property("Name").ok())
        .unwrap_or_default();
    if !still_active || after_title != title {
        return Ok(None);
    }
    let pid = bus_peer_pid(&bus, &frame.0).unwrap_or(0);
    Ok(Some(ForegroundSnapshot {
        app_id: app_name.to_ascii_lowercase(),
        app_name,
        pid,
        window_id,
        title,
        url: extracted.url,
        content: extracted.content,
        focus_role: extracted.focus_role,
        focus_label: extracted.focus_label,
        focus_secure: extracted.focus_secure,
        is_private: extracted.is_private,
    }))
}

fn bus_peer_pid(bus: &Connection, bus_name: &str) -> Option<u32> {
    let dbus = Proxy::new(
        bus,
        "org.freedesktop.DBus",
        "/org/freedesktop/DBus",
        "org.freedesktop.DBus",
    )
    .ok()?;
    dbus.call("GetConnectionUnixProcessID", &(bus_name,)).ok()
}
