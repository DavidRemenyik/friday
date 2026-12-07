use std::collections::BTreeSet;
use std::time::Duration;

use friday_cloud::{DEFAULT_GATEWAY_URL, SealedCloud, SealedError, SealedService};
use url::Url;

const UNSEALED_GATEWAY_URL: &str = "https://friday-gateway-620690384067.europe-west1.run.app";
const HEALTH_TIMEOUT: Duration = Duration::from_secs(20);

// Mirrors `Account.sealedSelftest()` in `Sources/Friday/Account.swift` L295-311,
// plus live unlisted-digest and hermetic offline pinning checks that fail closed.
pub async fn sealed_selftest() -> bool {
    let Ok(gateway) = Url::parse(DEFAULT_GATEWAY_URL) else {
        println!("Sealed selftest: invalid default gateway URL: FAILED");
        return false;
    };
    let Ok(unsealed) = Url::parse(UNSEALED_GATEWAY_URL) else {
        println!("Sealed selftest: invalid unsealed probe URL: FAILED");
        return false;
    };
    let released = SealedService::released("gateway");
    if released.is_empty() {
        println!("Sealed selftest: released gateway digests are embedded: FAILED");
        return false;
    }

    let trusted = check_trusted_gateway(&gateway, &released).await;
    let empty_refused = check_digest_refused(&gateway, BTreeSet::new()).await;
    let unlisted = BTreeSet::from([format!("sha256:{}", "0".repeat(64))]);
    let unlisted_refused = check_digest_refused(&gateway, unlisted).await;
    let unsealed_refused = !reaches_health(&unsealed, &released).await;

    let mut cases = vec![
        ("released gateway build is trusted", trusted),
        ("gateway with no released digests is refused", empty_refused),
        (
            "gateway with an unlisted image digest is refused",
            unlisted_refused,
        ),
        ("a server that does not attest is refused", unsealed_refused),
    ];

    let hermetic = friday_cloud::selftest::hermetic_checks().await;
    if hermetic.is_empty() {
        println!("Sealed selftest: hermetic checks ran: FAILED");
        return false;
    }
    cases.extend(hermetic);

    for (name, passed) in &cases {
        println!(
            "Sealed selftest: {name}: {}",
            if *passed { "ok" } else { "FAILED" }
        );
    }
    cases.iter().all(|(_, passed)| *passed)
}

async fn check_trusted_gateway(gateway: &Url, released: &BTreeSet<String>) -> bool {
    let Ok(cloud) = SealedCloud::new(vec![SealedService::new(gateway.clone(), released.clone())])
    else {
        return false;
    };
    let Ok(attested) = cloud.attest(gateway).await else {
        return false;
    };
    if !released.contains(attested.digest()) || attested.leaf().is_none() {
        return false;
    }
    health_ok(&cloud, gateway).await
}

async fn check_digest_refused(gateway: &Url, digests: BTreeSet<String>) -> bool {
    let Ok(cloud) = SealedCloud::new(vec![SealedService::new(gateway.clone(), digests)]) else {
        return false;
    };
    let attest_refused = matches!(
        cloud.attest(gateway).await,
        Err(SealedError::UnreleasedDigest)
    );
    let health_refused = !health_ok(&cloud, gateway).await;
    attest_refused && health_refused
}

async fn reaches_health(base: &Url, digests: &BTreeSet<String>) -> bool {
    let Ok(cloud) = SealedCloud::new(vec![SealedService::new(base.clone(), digests.clone())])
    else {
        return false;
    };
    health_ok(&cloud, base).await
}

async fn health_ok(cloud: &SealedCloud, base: &Url) -> bool {
    let Ok(url) = base.join("health") else {
        return false;
    };
    cloud
        .client()
        .get(url)
        .timeout(HEALTH_TIMEOUT)
        .send()
        .await
        .is_ok_and(|reply| reply.status().as_u16() == 200)
}
