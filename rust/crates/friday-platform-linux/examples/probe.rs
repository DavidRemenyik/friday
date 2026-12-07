#[cfg(target_os = "linux")]
#[path = "probe/linux.rs"]
mod linux;

#[cfg(target_os = "linux")]
fn main() -> std::process::ExitCode {
    linux::main()
}

#[cfg(not(target_os = "linux"))]
fn main() -> std::process::ExitCode {
    let name = std::env::args().nth(1).unwrap_or_else(|| "unknown".into());
    println!("PROBE UNSUPPORTED {name} Linux only");
    std::process::ExitCode::FAILURE
}
