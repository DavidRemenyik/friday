use std::fs;

use crate::linux_install::{LinuxInstallOptions, install_linux_atomic};
use crate::platform::{Arch, TargetOs, TargetPlatform};
use crate::selftest_fixture::{
    MockSigner, build_linux_tarball, build_release_fixture, routes_from_fixture,
};
use crate::selftest_mock::MockServer;
use crate::selftest_refusals::{run_refusal_checks, seed_scratch_linux};
use crate::selftest_windows::check_windows_platform;
use crate::version::CurrentBuild;
use crate::{Updater, UpdaterConfig};

pub(crate) const SENTINEL_OLD_BIN: &[u8] = b"#!/bin/sh\necho friday-0.1.0-sentinel\n";
pub(crate) const VALID_NEW_BIN: &[u8] = b"#!/bin/sh\necho friday-0.2.0-updated\n";

#[derive(Debug)]
pub(crate) struct CaseOutcome {
    pub(crate) name: &'static str,
    pub(crate) passed: bool,
    pub(crate) detail: String,
}

impl CaseOutcome {
    pub(crate) fn pass(name: &'static str, detail: impl Into<String>) -> Self {
        Self {
            name,
            passed: true,
            detail: detail.into(),
        }
    }

    pub(crate) fn fail(name: &'static str, detail: impl Into<String>) -> Self {
        Self {
            name,
            passed: false,
            detail: detail.into(),
        }
    }
}

pub async fn run_selftest() -> bool {
    let mut outcomes = vec![
        check_valid_linux_install().await,
        check_linux_atomic_rollback().await,
    ];
    outcomes.extend(run_refusal_checks().await);
    outcomes.push(check_windows_platform().await);

    let mut all_ok = true;
    for outcome in &outcomes {
        let status = if outcome.passed { "ok" } else { "FAIL" };
        println!(
            "updater selftest: {}: {status} ({})",
            outcome.name, outcome.detail
        );
        if !outcome.passed {
            all_ok = false;
        }
    }
    all_ok
}

async fn check_valid_linux_install() -> CaseOutcome {
    let name = "valid update installs into scratch home";
    let Ok(signer) = MockSigner::generate() else {
        return CaseOutcome::fail(name, "key generation failed");
    };
    let Ok(pub_key) = signer.public_key() else {
        return CaseOutcome::fail(name, "public key failed");
    };
    let platform = TargetPlatform::new(TargetOs::Linux, Arch::current());
    let stem = format!("friday-0.2.0-linux-{}", platform.arch.as_str());
    let Ok(tarball) = build_linux_tarball(&stem, VALID_NEW_BIN) else {
        return CaseOutcome::fail(name, "tarball creation failed");
    };
    let Ok(server) = MockServer::start_with(|base| {
        let fixture =
            build_release_fixture(base, platform, "0.2.0", 200, tarball, &signer, &signer)?;
        Ok(routes_from_fixture(platform.os, &fixture))
    })
    .await
    else {
        return CaseOutcome::fail(name, "mock server failed");
    };
    let Ok(scratch) = tempfile::tempdir() else {
        return CaseOutcome::fail(name, "tempdir failed");
    };
    let roots = seed_scratch_linux(scratch.path());
    let staging = scratch.path().join("staging");

    let Ok(cfg) = UpdaterConfig::new(Some(server.base_url.as_str()), platform, pub_key) else {
        return CaseOutcome::fail(name, "updater config failed");
    };
    let Ok(updater) = Updater::new(cfg) else {
        return CaseOutcome::fail(name, "updater init failed");
    };
    let Ok(current) = CurrentBuild::new("0.1.0", 100, "aaaa111") else {
        return CaseOutcome::fail(name, "current build failed");
    };
    let release = match updater.require_upgrade(&current).await {
        Ok(rel) => rel,
        Err(err) => return CaseOutcome::fail(name, format!("upgrade check failed: {err}")),
    };
    let mut progress_hits: usize = 0;
    let download = match updater
        .download_verified(release, &staging, |p| {
            if p.downloaded > 0 {
                progress_hits = progress_hits.saturating_add(1);
            }
        })
        .await
    {
        Ok(dl) => dl,
        Err(err) => return CaseOutcome::fail(name, format!("download verify failed: {err}")),
    };
    let opts = LinuxInstallOptions {
        refresh_desktop_caches: false,
        ..LinuxInstallOptions::default()
    };
    let report = match install_linux_atomic(&download, &roots, opts) {
        Ok(rep) => rep,
        Err(err) => return CaseOutcome::fail(name, format!("atomic install failed: {err}")),
    };

    let installed_bin = fs::read(&report.bin_path).unwrap_or_default();
    let app_desktop =
        fs::read_to_string(roots.data_home.join("applications").join("friday.desktop"))
            .unwrap_or_default();
    let manifest = fs::read_to_string(roots.manifest_path()).unwrap_or_default();
    if installed_bin != VALID_NEW_BIN
        || progress_hits == 0
        || !app_desktop.contains("X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2")
        || !app_desktop.contains(&format!("Exec={} %u", report.bin_path.display()))
        || !manifest.contains(&report.bin_path.to_string_lossy().into_owned())
    {
        return CaseOutcome::fail(name, "installed files or desktop entry did not match");
    }
    CaseOutcome::pass(
        name,
        format!(
            "installed {} to {} ({} files, {} progress events)",
            report.version,
            report.bin_path.display(),
            report.installed_files.len(),
            progress_hits
        ),
    )
}

async fn check_linux_atomic_rollback() -> CaseOutcome {
    let name = "atomic Linux rollback restores prior install on failure";
    let Ok(signer) = MockSigner::generate() else {
        return CaseOutcome::fail(name, "key generation failed");
    };
    let Ok(pub_key) = signer.public_key() else {
        return CaseOutcome::fail(name, "public key failed");
    };
    let platform = TargetPlatform::new(TargetOs::Linux, Arch::current());
    let stem = format!("friday-0.2.0-linux-{}", platform.arch.as_str());
    let Ok(tarball) = build_linux_tarball(&stem, VALID_NEW_BIN) else {
        return CaseOutcome::fail(name, "tarball creation failed");
    };
    let Ok(server) = MockServer::start_with(|base| {
        let fixture =
            build_release_fixture(base, platform, "0.2.0", 200, tarball, &signer, &signer)?;
        Ok(routes_from_fixture(platform.os, &fixture))
    })
    .await
    else {
        return CaseOutcome::fail(name, "mock server failed");
    };
    let Ok(scratch) = tempfile::tempdir() else {
        return CaseOutcome::fail(name, "tempdir failed");
    };
    let roots = seed_scratch_linux(scratch.path());
    let blocker = roots.config_home.join("autostart").join("friday.desktop");
    if fs::create_dir_all(&blocker).is_err() {
        return CaseOutcome::fail(name, "could not create rollback trigger directory");
    }
    let Ok(cfg) = UpdaterConfig::new(Some(server.base_url.as_str()), platform, pub_key) else {
        return CaseOutcome::fail(name, "config failed");
    };
    let Ok(updater) = Updater::new(cfg) else {
        return CaseOutcome::fail(name, "updater failed");
    };
    let Ok(current) = CurrentBuild::new("0.1.0", 100, "aaaa111") else {
        return CaseOutcome::fail(name, "build failed");
    };
    let Ok(release) = updater.require_upgrade(&current).await else {
        return CaseOutcome::fail(name, "upgrade failed");
    };
    let Ok(download) = updater
        .download_verified(release, &scratch.path().join("staging"), |_| {})
        .await
    else {
        return CaseOutcome::fail(name, "download failed");
    };
    let opts = LinuxInstallOptions {
        refresh_desktop_caches: false,
        ..LinuxInstallOptions::default()
    };
    let res = install_linux_atomic(&download, &roots, opts);
    let restored = fs::read(roots.bin_path()).unwrap_or_default();
    if res.is_err() && restored == SENTINEL_OLD_BIN {
        CaseOutcome::pass(
            name,
            "failed mid-swap and restored original bin/friday intact",
        )
    } else {
        CaseOutcome::fail(
            name,
            format!("expected rollback error with original binary, got {res:?}"),
        )
    }
}
