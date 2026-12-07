use std::io::Cursor;
use std::process::{Command, Output};

use friday_platform::{CaptureRequest, Display, Frame, PlatformError, Screen};

use crate::frame;
use crate::output::Outputs;

mod input;
mod talk;

pub(super) use talk::listen;

pub(super) struct Hyprland;

impl Screen for Hyprland {
    fn displays(&self) -> Result<Vec<Display>, PlatformError> {
        Ok(Outputs::connect()?.displays())
    }

    fn capture(&self, request: CaptureRequest) -> Result<Frame, PlatformError> {
        let outputs = Outputs::connect()?;
        let display = match outputs.select(request.display) {
            Ok(output) => &output.display,
            Err(PlatformError::Unsupported { .. }) if request.display.is_none() => {
                let position = run(timed("hyprctl").args(["-j", "cursorpos"]), frame::WHAT)?;
                let data: serde_json::Value = serde_json::from_slice(&position.stdout)
                    .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
                let coordinates = data
                    .get("x")
                    .and_then(serde_json::Value::as_f64)
                    .zip(data.get("y").and_then(serde_json::Value::as_f64))
                    .ok_or_else(|| {
                        crate::invalid(frame::WHAT, "Hyprland did not return pointer coordinates")
                    })?;
                &outputs.at(coordinates)?.display
            }
            Err(error) => return Err(error),
        };
        let mut command = timed("grim");
        command.args(["-o", &display.name, "-t", "png"]);
        if request.cursor {
            command.arg("-c");
        }
        let captured = run(command.arg("-"), frame::WHAT)?;
        frame::png(Cursor::new(captured.stdout), display)
    }
}

pub(super) fn timed(program: &str) -> Command {
    let mut command = Command::new("timeout");
    command.args(["--kill-after=1", "8", program]);
    command
}

pub(super) fn run(command: &mut Command, what: &'static str) -> Result<Output, PlatformError> {
    let output = command
        .output()
        .map_err(|error| PlatformError::failed(what, error))?;
    if output.status.success() {
        return Ok(output);
    }
    let detail = String::from_utf8_lossy(&output.stderr);
    if output.status.code() == Some(127) || detail.contains("does not support") {
        return Err(PlatformError::unsupported(what, detail.trim()));
    }
    Err(PlatformError::failed(
        what,
        std::io::Error::other(format!("{}: {}", output.status, detail.trim())),
    ))
}
