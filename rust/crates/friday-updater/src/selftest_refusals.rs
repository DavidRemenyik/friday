use std::collections::HashMap;
use std::fs;
use std::path::Path;

use crate::error::UpdaterError;
use crate::linux_install::LinuxInstallRoots;
use crate::platform::{Arch, TargetOs, TargetPlatform};
use crate::selftest::{CaseOutcome, SENTINEL_OLD_BIN, VALID_NEW_BIN};
use crate::selftest_fixture::{
    BuiltFixture, MockSigner, build_linux_tarball, build_release_fixture, routes_from_fixture,
};
use crate::selftest_mock::{MockRoute, MockServer};
use crate::version::CurrentBuild;
use crate::{Updater, UpdaterConfig};

struct RefusalSpec<'a> {
    name: &'static str,
    current: (&'a str, u64),
    release: (&'a str, u64),
    bin: &'a [u8],
    max_download: Option<u64>,
    wrong_manifest_key: bool,
    wrong_artifact_key: bool,
}

pub(crate) async fn run_refusal_checks() -> Vec<CaseOutcome> {
    let mut results = run_signature_and_manifest_refusals().await;
    results.extend(run_download_and_version_refusals().await);
    results
}

async fn run_signature_and_manifest_refusals() -> Vec<CaseOutcome> {
    vec![
        run_refusal_case(
            RefusalSpec {
                name: "wrong manifest signature is refused",
                current: ("0.1.0", 100),
                release: ("0.2.0", 200),
                bin: VALID_NEW_BIN,
                max_download: None,
                wrong_manifest_key: true,
                wrong_artifact_key: false,
            },
            |_, _| {},
            |err| matches!(err, UpdaterError::InvalidManifestSignature(_)),
        )
        .await,
        run_refusal_case(
            RefusalSpec {
                name: "wrong artifact signature is refused",
                current: ("0.1.0", 100),
                release: ("0.2.0", 200),
                bin: VALID_NEW_BIN,
                max_download: None,
                wrong_manifest_key: false,
                wrong_artifact_key: true,
            },
            |_, _| {},
            |err| matches!(err, UpdaterError::InvalidArtifactSignature(_)),
        )
        .await,
        run_refusal_case(
            RefusalSpec {
                name: "tampered manifest is refused",
                current: ("0.1.0", 100),
                release: ("0.2.0", 200),
                bin: VALID_NEW_BIN,
                max_download: None,
                wrong_manifest_key: false,
                wrong_artifact_key: false,
            },
            |routes, f| {
                let tampered = String::from_utf8_lossy(&f.manifest_bytes)
                    .replace("Signed updater release", "Tampered release notes");
                routes.insert(
                    "/releases/linux/latest.json".to_owned(),
                    MockRoute::ok(tampered.into_bytes()),
                );
            },
            |err| matches!(err, UpdaterError::InvalidManifestSignature(_)),
        )
        .await,
    ]
}

async fn run_download_and_version_refusals() -> Vec<CaseOutcome> {
    vec![
        run_refusal_case(
            RefusalSpec {
                name: "wrong SHA-256 hash is refused",
                current: ("0.1.0", 100),
                release: ("0.2.0", 200),
                bin: VALID_NEW_BIN,
                max_download: None,
                wrong_manifest_key: false,
                wrong_artifact_key: false,
            },
            |routes, f| {
                let mut corrupted = f.artifact_bytes.clone();
                if let Some(first) = corrupted.first_mut() {
                    *first ^= 0xff;
                }
                routes.insert(f.artifact_path.clone(), MockRoute::ok(corrupted));
            },
            |err| matches!(err, UpdaterError::HashMismatch { .. }),
        )
        .await,
        run_refusal_case(
            RefusalSpec {
                name: "downgrade is refused",
                current: ("0.2.0", 200),
                release: ("0.1.9", 199),
                bin: VALID_NEW_BIN,
                max_download: None,
                wrong_manifest_key: false,
                wrong_artifact_key: false,
            },
            |_, _| {},
            |err| matches!(err, UpdaterError::DowngradeRefused { .. }),
        )
        .await,
        run_refusal_case(
            RefusalSpec {
                name: "oversized download is refused",
                current: ("0.1.0", 100),
                release: ("0.2.0", 200),
                bin: &[b'A'; 128],
                max_download: Some(512),
                wrong_manifest_key: false,
                wrong_artifact_key: false,
            },
            |routes, f| {
                routes.insert(
                    f.artifact_path.clone(),
                    MockRoute::chunked_ok(vec![b'B'; 8192]),
                );
            },
            |err| matches!(err, UpdaterError::OversizedDownload { .. }),
        )
        .await,
    ]
}

async fn run_refusal_case<M, P>(spec: RefusalSpec<'_>, mutate: M, matches_err: P) -> CaseOutcome
where
    M: FnOnce(&mut HashMap<String, MockRoute>, &BuiltFixture),
    P: FnOnce(&UpdaterError) -> bool,
{
    let (Ok(trusted), Ok(rogue)) = (MockSigner::generate(), MockSigner::generate()) else {
        return CaseOutcome::fail(spec.name, "key generation failed");
    };
    let manifest_signer = if spec.wrong_manifest_key {
        &rogue
    } else {
        &trusted
    };
    let artifact_signer = if spec.wrong_artifact_key {
        &rogue
    } else {
        &trusted
    };
    let platform = TargetPlatform::new(TargetOs::Linux, Arch::current());
    let stem = format!("friday-{}-linux-{}", spec.release.0, platform.arch.as_str());
    let Ok(tarball) = build_linux_tarball(&stem, spec.bin) else {
        return CaseOutcome::fail(spec.name, "tarball build failed");
    };
    let Ok(server) = MockServer::start_with(|base| {
        let fixture = build_release_fixture(
            base,
            platform,
            spec.release.0,
            spec.release.1,
            tarball,
            manifest_signer,
            artifact_signer,
        )?;
        let mut routes = routes_from_fixture(platform.os, &fixture);
        mutate(&mut routes, &fixture);
        Ok(routes)
    })
    .await
    else {
        return CaseOutcome::fail(spec.name, "mock server failed");
    };
    let Ok(dir) = tempfile::tempdir() else {
        return CaseOutcome::fail(spec.name, "tempdir failed");
    };
    let roots = seed_scratch_linux(dir.path());
    let Ok(pub_key) = trusted.public_key() else {
        return CaseOutcome::fail(spec.name, "pubkey failed");
    };
    let Ok(mut cfg) = UpdaterConfig::new(Some(server.base_url.as_str()), platform, pub_key) else {
        return CaseOutcome::fail(spec.name, "config failed");
    };
    if let Some(limit) = spec.max_download {
        cfg.max_download_bytes = limit;
    }
    let Ok(updater) = Updater::new(cfg) else {
        return CaseOutcome::fail(spec.name, "updater failed");
    };
    let Ok(current) = CurrentBuild::new(spec.current.0, spec.current.1, "aaaa111") else {
        return CaseOutcome::fail(spec.name, "current build failed");
    };

    let result = match updater.require_upgrade(&current).await {
        Ok(release) => updater
            .download_verified(release, &dir.path().join("staging"), |_| {})
            .await
            .map(|_| ()),
        Err(err) => Err(err),
    };
    match result {
        Err(ref err) if matches_err(err) && sentinel_intact(&roots) => {
            CaseOutcome::pass(spec.name, err.to_string())
        }
        other => CaseOutcome::fail(spec.name, format!("unexpected outcome: {other:?}")),
    }
}

pub(crate) fn seed_scratch_linux(scratch: &Path) -> LinuxInstallRoots {
    let roots = LinuxInstallRoots::from_home(scratch);
    let _mk = fs::create_dir_all(&roots.bin_dir);
    let _seed = fs::write(roots.bin_path(), SENTINEL_OLD_BIN);
    roots
}

fn sentinel_intact(roots: &LinuxInstallRoots) -> bool {
    fs::read(roots.bin_path()).is_ok_and(|bytes| bytes == SENTINEL_OLD_BIN)
}
