use std::process::ExitCode;

#[tokio::main]
async fn main() -> ExitCode {
    let mut args = std::env::args().skip(1);
    let Some(name) = args.next() else {
        eprintln!("usage: selftest_runner <name> [args...]");
        return ExitCode::from(2);
    };
    let rest: Vec<String> = args.collect();
    let registry = friday_core::selftest::Registry::with_builtins();
    let code = registry.run(&name, &rest).await;
    let byte = u8::try_from(code).unwrap_or(1);
    ExitCode::from(byte)
}
