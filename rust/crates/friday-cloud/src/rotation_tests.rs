use std::collections::BTreeSet;
use std::sync::PoisonError;
use std::sync::atomic::Ordering;
use std::time::Duration;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use rsa::pkcs8::EncodePublicKey as _;
use rsa::rand_core::OsRng;
use rsa::{RsaPrivateKey, RsaPublicKey};
use url::Url;

use crate::cloud::SealedCloud;
use crate::service::SealedService;
use crate::test_server::{
    ServerConfig, TestCa, TestResult, make_acceptor, new_rsa_signer, spawn_jwks_server,
    spawn_tls_server,
};

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn refused_key_change_then_valid_rotation_recovers_on_same_client() -> TestResult {
    let ca = TestCa::new()?;
    let (cert_a, key_a, leaf_a) = ca.issue_localhost()?;
    let (cert_b, key_b, _leaf_b) = ca.issue_localhost()?;
    let (cert_c, key_c, leaf_c) = ca.issue_localhost()?;
    let (signer, jwks_json) = new_rsa_signer()?;
    let (jwks_url, _stop_jwks) = spawn_jwks_server(jwks_json).await?;

    let box_private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let box_pub_der = RsaPublicKey::from(&box_private)
        .to_public_key_der()?
        .as_bytes()
        .to_vec();
    let box_pub_pem = format!(
        "-----BEGIN PUBLIC KEY-----\n{}\n-----END PUBLIC KEY-----\n",
        STANDARD.encode(&box_pub_der)
    );
    let digest = format!("sha256:{}", "b".repeat(64));

    let server = spawn_tls_server(ServerConfig {
        cert: cert_a,
        key: key_a,
        leaf_hash: leaf_a,
        signer,
        digest: digest.clone(),
        box_pub_pem,
        box_pub_der,
    })
    .await?;
    let base = Url::parse(&format!("https://127.0.0.1:{}", server.addr.port()))?;
    let service = SealedService::new(base.clone(), BTreeSet::from([digest]));
    let cloud = SealedCloud::with_test_roots(vec![service], Some(jwks_url), ca.roots)?;

    let initial = cloud.client().get(base.join("health")?).send().await?;
    assert_eq!(initial.status().as_u16(), 200);

    let (attest_before_refuse, health_before_refuse) = {
        let mut guard = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.acceptor = make_acceptor(cert_b, key_b)?;
        guard.fail_attest = true;
        (
            guard.attest_hits.load(Ordering::SeqCst),
            guard.health_hits.load(Ordering::SeqCst),
        )
    };
    let refused = tokio::time::timeout(
        Duration::from_secs(5),
        cloud.client().get(base.join("health")?).send(),
    )
    .await?;
    assert!(refused.is_err());
    {
        let guard = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        assert_eq!(
            guard.attest_hits.load(Ordering::SeqCst),
            attest_before_refuse + 1
        );
        assert_eq!(
            guard.health_hits.load(Ordering::SeqCst),
            health_before_refuse
        );
    }

    let (attest_before_rotate, health_before_rotate) = {
        let mut guard = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.acceptor = make_acceptor(cert_c, key_c)?;
        guard.leaf_for_token = leaf_c;
        guard.fail_attest = false;
        (
            guard.attest_hits.load(Ordering::SeqCst),
            guard.health_hits.load(Ordering::SeqCst),
        )
    };
    let recovered = tokio::time::timeout(
        Duration::from_secs(5),
        cloud.client().get(base.join("health")?).send(),
    )
    .await??;
    assert_eq!(recovered.status().as_u16(), 200);
    {
        let guard = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        assert_eq!(
            guard.attest_hits.load(Ordering::SeqCst),
            attest_before_rotate + 1
        );
        assert_eq!(
            guard.health_hits.load(Ordering::SeqCst),
            health_before_rotate + 1
        );
    }
    Ok(())
}
