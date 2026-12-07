#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

#[cfg(windows)]
use friday_setup_windows::cli::Mode;
use friday_setup_windows::cli::{CliOptions, ExitCode};
#[cfg(windows)]
use friday_setup_windows::win;
use std::process;

fn main() {
    let opts = match CliOptions::parse(std::env::args().skip(1)) {
        Ok(opts) => opts,
        Err(msg) => {
            #[cfg(windows)]
            attach_parent_console();
            eprintln!("FridaySetup: {msg}");
            process::exit(ExitCode::InvalidArgs.code());
        }
    };

    let code = run(opts);
    process::exit(code.code());
}

#[cfg(windows)]
fn run(opts: CliOptions) -> ExitCode {
    if opts.silent || opts.mode == Mode::Uninstall {
        attach_parent_console();
    }

    match opts.mode {
        Mode::Uninstall => match win::uninstall::run_uninstall(opts.purge_data) {
            Ok(()) => {
                println!("Friday uninstalled.");
                ExitCode::Success
            }
            Err(err) => {
                eprintln!("Friday uninstall failed: {err}");
                err.exit_code()
            }
        },
        Mode::Install if opts.silent => {
            match win::install::run_install(opts.qa_force_webview2_missing, |pct, msg| {
                println!("[{:>3}%] {msg}", round_pct(pct));
            }) {
                Ok(report) => {
                    println!(
                        "Friday {} installed ({:?}, closed_running={}). {}",
                        report.version, report.action, report.closed_running, report.webview2_note
                    );
                    if opts.should_launch_after_install()
                        && let Err(err) = win::process::launch_friday(&report.app_exe)
                    {
                        eprintln!("Failed to launch Friday: {err}");
                    }
                    ExitCode::Success
                }
                Err(err) => {
                    eprintln!("Friday install failed: {err}");
                    err.exit_code()
                }
            }
        }
        Mode::Install => match win::window::run_gui(opts) {
            Ok(code) => code,
            Err(err) => {
                attach_parent_console();
                eprintln!("FridaySetup window error: {err}");
                err.exit_code()
            }
        },
    }
}

#[cfg(not(windows))]
fn run(_opts: CliOptions) -> ExitCode {
    eprintln!("FridaySetup is only supported on Windows.");
    ExitCode::GeneralError
}

#[cfg(windows)]
fn attach_parent_console() {
    use windows::Win32::System::Console::{ATTACH_PARENT_PROCESS, AttachConsole};
    // SAFETY: `AttachConsole(ATTACH_PARENT_PROCESS)` attaches to the parent console if one exists.
    let _attached = unsafe { AttachConsole(ATTACH_PARENT_PROCESS) }.is_ok();
}

#[cfg(windows)]
fn round_pct(frac: f32) -> u8 {
    #[expect(
        clippy::cast_possible_truncation,
        clippy::cast_sign_loss,
        reason = "clamped to 0..=100"
    )]
    {
        (frac.clamp(0.0, 1.0) * 100.0).round() as u8
    }
}
