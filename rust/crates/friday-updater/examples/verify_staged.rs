use std::env;
use std::process::ExitCode;

use friday_updater::{
    Arch, CurrentBuild, ReleasePublicKey, TargetOs, TargetPlatform, Updater, UpdaterConfig,
};

#[tokio::main]
async fn main() -> ExitCode {
    match run().await {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("verify_staged error: {err}");
            ExitCode::FAILURE
        }
    }
}

async fn run() -> Result<(), String> {
    let mut base_url: Option<String> = None;
    let mut os = TargetOs::Windows;
    let mut arch = Arch::X86_64;
    let mut expect_refusal = false;

    let mut args = env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--base-url" => base_url = args.next(),
            "--os" => {
                let raw = args.next().ok_or("missing value for --os")?;
                os = match raw.as_str() {
                    "linux" => TargetOs::Linux,
                    "windows" => TargetOs::Windows,
                    other => return Err(format!("unsupported --os '{other}'")),
                };
            }
            "--arch" => {
                let raw = args.next().ok_or("missing value for --arch")?;
                arch = match raw.as_str() {
                    "x86_64" => Arch::X86_64,
                    "aarch64" => Arch::Aarch64,
                    other => return Err(format!("unsupported --arch '{other}'")),
                };
            }
            "--expect-refusal" => expect_refusal = true,
            other => return Err(format!("unknown argument '{other}'")),
        }
    }

    let base = base_url.ok_or("usage: verify_staged --base-url URL --os linux|windows [--arch x86_64|aarch64] [--expect-refusal]")?;
    let pubkey = ReleasePublicKey::embedded().map_err(|e| e.to_string())?;
    let platform = TargetPlatform::new(os, arch);
    let config = UpdaterConfig::new(Some(&base), platform, pubkey).map_err(|e| e.to_string())?;
    let updater = Updater::new(config).map_err(|e| e.to_string())?;
    let current = CurrentBuild::new("0.0.1", 0, "0000000").map_err(|e| e.to_string())?;
    let staging = tempfile::tempdir().map_err(|e| e.to_string())?;

    let outcome = async {
        let release = updater.require_upgrade(&current).await?;
        let download = updater
            .download_verified(release.clone(), staging.path(), |_| {})
            .await?;
        Ok::<_, friday_updater::UpdaterError>((release, download))
    }
    .await;

    match (expect_refusal, outcome) {
        (false, Ok((release, download))) => {
            println!(
                "ACCEPT {platform}: version={} build={} filename={} size={} sha256={} staged={}",
                release.version,
                release.build,
                release.filename,
                release.size,
                release.sha256,
                download.staged_path().display(),
            );
            Ok(())
        }
        (false, Err(err)) => Err(format!("expected acceptance for {platform}, got: {err}")),
        (true, Ok((release, _))) => Err(format!(
            "expected signature refusal for {platform}, but accepted {}",
            release.filename
        )),
        (true, Err(err)) => {
            println!("REFUSE {platform}: {err}");
            Ok(())
        }
    }
}
