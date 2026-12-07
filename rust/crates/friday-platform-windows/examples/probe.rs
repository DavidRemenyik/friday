use std::process::ExitCode;

#[cfg(windows)]
#[path = "probe/desktop.rs"]
mod desktop;

fn main() -> ExitCode {
    let name = std::env::args().nth(1).unwrap_or_default();
    let name = match name.as_str() {
        "displays" => "displays",
        "capture" => "capture",
        "input" => "input",
        "talk-key" => "talk-key",
        "field" => "field",
        _ => "unknown",
    };
    let (state, detail) = run(name);
    let detail = detail.replace(['\r', '\n'], " ");
    #[expect(
        clippy::print_stdout,
        reason = "The probe's one-line machine-readable result is its CLI output"
    )]
    {
        println!("PROBE {state} {name} {detail}");
    }
    if state == "PASS" {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

#[cfg(windows)]
fn run(name: &str) -> (&'static str, String) {
    match desktop::run(name) {
        Ok(detail) => ("PASS", detail),
        Err(error @ friday_platform::PlatformError::Unsupported { .. }) => {
            ("UNSUPPORTED", error.to_string())
        }
        Err(error) => ("FAIL", error.to_string()),
    }
}

#[cfg(not(windows))]
fn run(_: &str) -> (&'static str, String) {
    (
        "UNSUPPORTED",
        "requires an interactive Windows desktop".to_owned(),
    )
}
