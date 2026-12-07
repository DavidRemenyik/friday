use std::collections::BTreeSet;
use std::future::Future;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex, PoisonError, mpsc};
use std::thread::JoinHandle;
use std::time::Duration;

use tokio::sync::oneshot;
use url::Url;

use crate::cloud::SealedCloud;
use crate::error::SealedError;
use crate::service::SealedService;
use crate::test_server::{
    AttestServerState, ServerConfig, TestCa, cached_box_public_key, make_acceptor, new_rsa_signer,
    spawn_jwks_server, spawn_tls_server,
};

// Short bound well under CONNECT_TIMEOUT (15s) and ATTEST_TIMEOUT (30s) so timeouts never masquerade as pin refusals.
const CHECK_BOUND: Duration = Duration::from_secs(5);

struct ServerRuntime {
    shutdown: Option<oneshot::Sender<()>>,
    thread: Option<JoinHandle<()>>,
}

impl Drop for ServerRuntime {
    fn drop(&mut self) {
        if let Some(tx) = self.shutdown.take() {
            let _stopped = tx.send(());
        }
        if let Some(handle) = self.thread.take() {
            let _joined = handle.join();
        }
    }
}

struct HermeticFixture {
    ca: TestCa,
    base: Url,
    jwks_url: Url,
    digest: String,
    leaf_a: String,
    state: Arc<Mutex<AttestServerState>>,
    _runtime: ServerRuntime,
}

pub async fn hermetic_checks() -> Vec<(&'static str, bool)> {
    let Some(fixture) = setup_fixture() else {
        return vec![
            ("hermetic released build is trusted", false),
            ("hermetic unlisted image digest is refused", false),
            (
                "hermetic changed TLS key after attestation is refused",
                false,
            ),
            ("hermetic rotation to a valid new TLS key re-attests", false),
        ];
    };

    let (trusted, cloud) = check_released_trusted(&fixture).await;
    let unlisted_refused = check_unlisted_digest_refused(&fixture).await;
    let changed_key_refused = match cloud.as_ref() {
        Some(active) => check_changed_key_refused(&fixture, active).await,
        None => false,
    };
    let rotation_re_attests = match cloud.as_ref() {
        Some(active) => check_valid_rotation_re_attests(&fixture, active).await,
        None => false,
    };

    vec![
        ("hermetic released build is trusted", trusted),
        (
            "hermetic unlisted image digest is refused",
            unlisted_refused,
        ),
        (
            "hermetic changed TLS key after attestation is refused",
            changed_key_refused,
        ),
        (
            "hermetic rotation to a valid new TLS key re-attests",
            rotation_re_attests,
        ),
    ]
}

fn setup_fixture() -> Option<HermeticFixture> {
    let ca = TestCa::new().ok()?;
    let (cert_a, key_a, leaf_a) = ca.issue_localhost().ok()?;
    let (signer, jwks_json) = new_rsa_signer().ok()?;
    let (box_pub_pem, box_pub_der) = cached_box_public_key()?;
    let digest = format!("sha256:{}", "e".repeat(64));

    let cfg = ServerConfig {
        cert: cert_a,
        key: key_a,
        leaf_hash: leaf_a.clone(),
        signer,
        digest: digest.clone(),
        box_pub_pem,
        box_pub_der,
    };

    // Dedicated runtime on its own thread keeps local servers responsive even when the caller uses current_thread.
    let (ready_tx, ready_rx) = mpsc::sync_channel(1);
    let (shutdown_tx, shutdown_rx) = oneshot::channel();
    let thread = std::thread::Builder::new()
        .name("friday-cloud-selftest".to_owned())
        .spawn(move || {
            let Ok(rt) = tokio::runtime::Builder::new_multi_thread()
                .worker_threads(2)
                .enable_all()
                .build()
            else {
                let _sent = ready_tx.send(None);
                return;
            };
            rt.block_on(async move {
                let Ok((jwks_url, _stop_jwks)) = spawn_jwks_server(jwks_json).await else {
                    let _sent = ready_tx.send(None);
                    return;
                };
                let Ok(server) = spawn_tls_server(cfg).await else {
                    let _sent = ready_tx.send(None);
                    return;
                };
                let Ok(base) = Url::parse(&format!("https://127.0.0.1:{}", server.addr.port()))
                else {
                    let _sent = ready_tx.send(None);
                    return;
                };
                let _sent = ready_tx.send(Some((base, jwks_url, Arc::clone(&server.state))));
                let _done = shutdown_rx.await;
            });
        })
        .ok()?;

    let (base, jwks_url, state) = ready_rx.recv().ok()??;
    Some(HermeticFixture {
        ca,
        base,
        jwks_url,
        digest,
        leaf_a,
        state,
        _runtime: ServerRuntime {
            shutdown: Some(shutdown_tx),
            thread: Some(thread),
        },
    })
}

async fn check_released_trusted(fixture: &HermeticFixture) -> (bool, Option<SealedCloud>) {
    let service = SealedService::new(
        fixture.base.clone(),
        BTreeSet::from([fixture.digest.clone()]),
    );
    let Ok(cloud) = SealedCloud::with_test_roots(
        vec![service],
        Some(fixture.jwks_url.clone()),
        fixture.ca.roots.clone(),
    ) else {
        return (false, None);
    };
    let (attest_before, health_before) = hit_counts(&fixture.state);
    let Some(Ok(attested)) = timed(cloud.attest(&fixture.base)).await else {
        return (false, None);
    };
    let (attest_mid, _) = hit_counts(&fixture.state);
    if attested.digest() != fixture.digest
        || attested.leaf() != Some(fixture.leaf_a.as_str())
        || attest_mid != attest_before + 1
    {
        return (false, None);
    }
    let ok = timed(health_status(&cloud, &fixture.base)).await == Some(Some(200))
        && hit_counts(&fixture.state).1 == health_before + 1;
    (ok, ok.then_some(cloud))
}

async fn check_unlisted_digest_refused(fixture: &HermeticFixture) -> bool {
    let unlisted = BTreeSet::from([format!("sha256:{}", "0".repeat(64))]);
    let service = SealedService::new(fixture.base.clone(), unlisted);
    let Ok(cloud) = SealedCloud::with_test_roots(
        vec![service],
        Some(fixture.jwks_url.clone()),
        fixture.ca.roots.clone(),
    ) else {
        return false;
    };
    let (attest_before, health_before) = hit_counts(&fixture.state);
    let attest_refused = matches!(
        timed(cloud.attest(&fixture.base)).await,
        Some(Err(SealedError::UnreleasedDigest))
    );
    let health_refused = timed(health_status(&cloud, &fixture.base)).await == Some(None);
    let (attest_after, health_after) = hit_counts(&fixture.state);
    attest_refused
        && health_refused
        && attest_after == attest_before + 2
        && health_after == health_before
}

async fn check_changed_key_refused(fixture: &HermeticFixture, cloud: &SealedCloud) -> bool {
    let Ok((cert_b, key_b, _)) = fixture.ca.issue_localhost() else {
        return false;
    };
    let Ok(acceptor) = make_acceptor(cert_b, key_b) else {
        return false;
    };
    let (attest_before, health_before) = {
        let mut guard = fixture.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.acceptor = acceptor;
        guard.fail_attest = true;
        (
            guard.attest_hits.load(Ordering::SeqCst),
            guard.health_hits.load(Ordering::SeqCst),
        )
    };
    let refused = timed(health_status(cloud, &fixture.base)).await == Some(None);
    let (attest_after, health_after) = hit_counts(&fixture.state);
    refused && attest_after == attest_before + 1 && health_after == health_before
}

async fn check_valid_rotation_re_attests(fixture: &HermeticFixture, cloud: &SealedCloud) -> bool {
    let Ok((cert_c, key_c, leaf_c)) = fixture.ca.issue_localhost() else {
        return false;
    };
    let Ok(acceptor) = make_acceptor(cert_c, key_c) else {
        return false;
    };
    let (attest_before, health_before) = {
        let mut guard = fixture.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.acceptor = acceptor;
        guard.leaf_for_token = leaf_c;
        guard.fail_attest = false;
        (
            guard.attest_hits.load(Ordering::SeqCst),
            guard.health_hits.load(Ordering::SeqCst),
        )
    };
    let ok = timed(health_status(cloud, &fixture.base)).await == Some(Some(200));
    let (attest_after, health_after) = hit_counts(&fixture.state);
    ok && attest_after == attest_before + 1 && health_after == health_before + 1
}

async fn timed<F: Future>(fut: F) -> Option<F::Output> {
    tokio::time::timeout(CHECK_BOUND, fut).await.ok()
}

async fn health_status(cloud: &SealedCloud, base: &Url) -> Option<u16> {
    let url = base.join("health").ok()?;
    let reply = cloud.client().get(url).send().await.ok()?;
    Some(reply.status().as_u16())
}

fn hit_counts(state: &Arc<Mutex<AttestServerState>>) -> (usize, usize) {
    let guard = state.lock().unwrap_or_else(PoisonError::into_inner);
    (
        guard.attest_hits.load(Ordering::SeqCst),
        guard.health_hits.load(Ordering::SeqCst),
    )
}
