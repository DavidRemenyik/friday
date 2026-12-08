use std::time::Duration;

use friday_platform::{PlatformError, Rect, WindowInfo};
use zbus::blocking::{Connection, Proxy, connection::Builder};
use zbus::zvariant::OwnedObjectPath;

pub(super) const WHAT: &str = "AT-SPI desktop";
pub(super) const ACCESSIBLE: &str = "org.a11y.atspi.Accessible";
pub(super) const COMPONENT: &str = "org.a11y.atspi.Component";
pub(super) const ROOT: &str = "/org/a11y/atspi/accessible/root";

const STATE_ACTIVE: u32 = 1 << 1;
const STATE_ICONIFIED: u32 = 1 << 15;
const ROLE_DIALOG: u32 = 16;
const ROLE_FRAME: u32 = 23;
const COORD_TYPE_SCREEN: u32 = 0;

pub(super) type Object = (String, OwnedObjectPath);

pub(super) fn list_windows() -> Result<Vec<WindowInfo>, PlatformError> {
    let bus = accessibility_bus()?;
    let root = Proxy::new(&bus, "org.a11y.atspi.Registry", ROOT, ACCESSIBLE).map_err(bus_error)?;
    let apps: Vec<Object> = root.call("GetChildren", &()).map_err(bus_error)?;
    let mut out = Vec::new();
    for app_obj in apps {
        let Ok(app_proxy) = proxy(&bus, &app_obj, ACCESSIBLE) else {
            continue;
        };
        let app_name: String = app_proxy.get_property("Name").unwrap_or_default();
        if app_name.is_empty() {
            continue;
        }
        let children: Vec<Object> = app_proxy.call("GetChildren", &()).unwrap_or_default();
        for child in children {
            let Ok(node) = proxy(&bus, &child, ACCESSIBLE) else {
                continue;
            };
            let role: u32 = node.call("GetRole", &()).unwrap_or(0);
            if role != ROLE_FRAME && role != ROLE_DIALOG {
                continue;
            }
            let title: String = node.get_property("Name").unwrap_or_default();
            let states: Vec<u32> = node.call("GetState", &()).unwrap_or_default();
            let active = states.first().is_some_and(|s| s & STATE_ACTIVE != 0);
            let minimized = states.first().is_some_and(|s| s & STATE_ICONIFIED != 0);
            let bounds = component_bounds(&bus, &child);
            out.push(WindowInfo {
                id: format!("{}:{}", child.0, child.1.as_str()),
                app: app_name.clone(),
                title,
                pid: 0,
                bounds,
                focused: active,
                minimized,
                hidden: false,
            });
        }
    }
    Ok(out)
}

fn component_bounds(bus: &Connection, object: &Object) -> Option<Rect> {
    let comp = proxy(bus, object, COMPONENT).ok()?;
    let (x, y, width, height): (i32, i32, i32, i32) =
        comp.call("GetExtents", &(COORD_TYPE_SCREEN,)).ok()?;
    (width > 0 && height > 0).then(|| Rect {
        x: f64::from(x),
        y: f64::from(y),
        width: f64::from(width),
        height: f64::from(height),
    })
}

pub(super) fn accessibility_bus() -> Result<Connection, PlatformError> {
    let timeout = Duration::from_secs(2);
    let session = Builder::session()
        .map_err(bus_error)?
        .method_timeout(timeout)
        .build()
        .map_err(bus_error)?;
    let address: String = Proxy::new(&session, "org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus")
        .map_err(bus_error)?
        .call("GetAddress", &())
        .map_err(bus_error)?;
    Builder::address(address.as_str())
        .map_err(bus_error)?
        .method_timeout(timeout)
        .build()
        .map_err(bus_error)
}

pub(super) fn proxy<'a>(
    bus: &'a Connection,
    object: &'a Object,
    interface: &'static str,
) -> Result<Proxy<'a>, PlatformError> {
    Proxy::new(bus, object.0.as_str(), object.1.as_str(), interface).map_err(bus_error)
}

pub(super) fn bus_error(error: zbus::Error) -> PlatformError {
    PlatformError::failed(WHAT, error)
}
