use std::collections::HashMap;
use std::fs::File;
use std::io::Read;
use std::time::Duration;

use friday_platform::{
    CaptureOptions, Display, DisplayId, Frame, OwnWindows, PlatformError, Screen,
};
use rustix::pipe::{PipeFlags, pipe_with};
use zbus::blocking::{Proxy, connection::Builder};
use zbus::zvariant::{Fd, OwnedValue, Value};

use crate::frame::{self, RawImage};
use crate::invalid;
use crate::output::Outputs;

mod fake_input;
mod input;
mod talk;

pub use talk::KdeShortcutTalkKey;

const SCREENSHOT_SERVICE: &str = "org.kde.KWin.ScreenShot2";
const SCREENSHOT_PATH: &str = "/org/kde/KWin/ScreenShot2";

pub(super) struct Kde;

impl Screen for Kde {
    fn displays(&self) -> Result<Vec<Display>, PlatformError> {
        Ok(Outputs::connect()?.displays())
    }

    fn capture_with(&self, options: CaptureOptions) -> Result<Frame, PlatformError> {
        let outputs = Outputs::connect()?;
        let bus = Builder::session()
            .map_err(screenshot_error)?
            .method_timeout(Duration::from_secs(10))
            .build()
            .map_err(screenshot_error)?;
        let proxy = Proxy::new(
            &bus,
            SCREENSHOT_SERVICE,
            SCREENSHOT_PATH,
            SCREENSHOT_SERVICE,
        )
        .map_err(screenshot_error)?;
        let (read_end, write_end) = pipe_with(PipeFlags::CLOEXEC)
            .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
        let shot_options = capture_options(options.cursor, options.own_windows);

        let (selected, results): (Option<&Display>, HashMap<String, OwnedValue>) =
            if let Some(id) = options.display {
                let display = &outputs.get(id)?.display;
                let reply = proxy
                    .call(
                        "CaptureScreen",
                        &(display.name.as_str(), shot_options, Fd::from(&write_end)),
                    )
                    .map_err(screenshot_error)?;
                (Some(display), reply)
            } else {
                let reply = proxy
                    .call("CaptureActiveScreen", &(shot_options, Fd::from(&write_end)))
                    .map_err(screenshot_error)?;
                (None, reply)
            };
        drop(write_end);

        let display = match selected {
            Some(display) => display,
            None => resolve_display(&outputs, &results)?,
        };
        let mut raw = Vec::new();
        File::from(read_end)
            .read_to_end(&mut raw)
            .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
        let meta = parse_metadata(&results)?;
        frame::qimage_raw(&raw, &meta, display)
    }

    fn pointer_display(&self) -> Result<Option<DisplayId>, PlatformError> {
        let displays = Outputs::connect()?.displays();
        Ok((displays.len() == 1)
            .then(|| displays.first().map(|d| d.id))
            .flatten())
    }
}

fn capture_options(
    include_cursor: bool,
    own_windows: OwnWindows,
) -> HashMap<&'static str, Value<'static>> {
    let mut options = HashMap::new();
    options.insert("include-cursor", Value::from(include_cursor));
    options.insert("native-resolution", Value::from(true));
    options.insert(
        "hide-caller-windows",
        Value::from(own_windows == OwnWindows::Exclude),
    );
    options
}

fn resolve_display<'a>(
    outputs: &'a Outputs,
    results: &HashMap<String, OwnedValue>,
) -> Result<&'a Display, PlatformError> {
    if let Some(name) = results
        .get("screen")
        .and_then(|value| <&str>::try_from(value).ok())
        && let Some(output) = outputs.by_name(name)
    {
        return Ok(&output.display);
    }
    Ok(&outputs.select(None)?.display)
}

fn parse_metadata(results: &HashMap<String, OwnedValue>) -> Result<RawImage, PlatformError> {
    let kind = results
        .get("type")
        .and_then(|value| <&str>::try_from(value).ok());
    if kind != Some("raw") {
        return Err(invalid(frame::WHAT, "expected raw KWin screenshot"));
    }
    let field = |name: &str| {
        results
            .get(name)
            .and_then(|value| u32::try_from(value).ok())
            .ok_or_else(|| invalid(frame::WHAT, "missing screenshot metadata"))
    };
    Ok(RawImage {
        width: field("width")?,
        height: field("height")?,
        stride: field("stride")?,
        format: field("format")?,
    })
}

fn screenshot_error(error: zbus::Error) -> PlatformError {
    match error {
        zbus::Error::MethodError(ref name, _, _)
            if matches!(
                name.as_str(),
                "org.kde.KWin.ScreenShot2.Error.NoAuthorized"
                    | "org.freedesktop.DBus.Error.AccessDenied"
            ) =>
        {
            PlatformError::Denied { what: frame::WHAT }
        }
        zbus::Error::MethodError(ref name, _, _)
            if matches!(
                name.as_str(),
                "org.freedesktop.DBus.Error.ServiceUnknown"
                    | "org.freedesktop.DBus.Error.UnknownMethod"
                    | "org.freedesktop.DBus.Error.NameHasNoOwner"
            ) =>
        {
            PlatformError::unsupported(frame::WHAT, name.as_str())
        }
        error => PlatformError::failed(frame::WHAT, error),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn capture_options_honors_own_windows_switch() {
        let included = capture_options(false, OwnWindows::Include);
        assert_eq!(included.get("include-cursor"), Some(&Value::from(false)));
        assert_eq!(included.get("native-resolution"), Some(&Value::from(true)));
        assert_eq!(
            included.get("hide-caller-windows"),
            Some(&Value::from(false))
        );

        let excluded = capture_options(true, OwnWindows::Exclude);
        assert_eq!(excluded.get("include-cursor"), Some(&Value::from(true)));
        assert_eq!(
            excluded.get("hide-caller-windows"),
            Some(&Value::from(true))
        );
    }
}
