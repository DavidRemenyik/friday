use std::collections::BTreeSet;

use serde_json::json;

use crate::der;
use crate::error::SealedError;
use crate::test_server::TestResult;
use crate::verify::ISSUER;
use crate::verify_fixture::Fixture;

#[test]
fn accepts_released_build_binding_nonce_tls_key_and_box_key() -> TestResult {
    let fx = Fixture::new()?;
    assert_eq!(fx.check(&fx.token(json!({}))?)?, fx.digest);
    let trailing_slash = fx.token(json!({ "aud": ["https://gateway.test/"] }))?;
    assert_eq!(fx.check(&trailing_slash)?, fx.digest);
    let empty_leaf = der::sha256_base64url(&[]);
    let http_token = fx.token(json!({ "eat_nonce": [fx.nonce, empty_leaf] }))?;
    let digests = BTreeSet::from([fx.digest.clone()]);
    assert_eq!(
        fx.check_with(&http_token, &fx.nonce, None, None, &digests)?,
        fx.digest
    );
    Ok(())
}

#[test]
fn refuses_unlisted_image_digest() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({}))?;
    let other = BTreeSet::from([format!("sha256:{}", "d".repeat(64))]);
    let res = fx.check_with(&token, &fx.nonce, Some(&fx.leaf), Some(&fx.box_key), &other);
    assert!(matches!(res, Err(SealedError::UnreleasedDigest)));
    Ok(())
}

#[test]
fn refuses_wrong_nonce() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({}))?;
    let other = der::base64url_encode(&[9u8; 32]);
    let digests = BTreeSet::from([fx.digest.clone()]);
    let res = fx.check_with(&token, &other, Some(&fx.leaf), Some(&fx.box_key), &digests);
    assert!(matches!(res, Err(SealedError::NonceMismatch)));
    Ok(())
}

#[test]
fn refuses_wrong_leaf_hash_in_eat_nonce() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({}))?;
    let other = der::base64url_encode(&[9u8; 32]);
    let digests = BTreeSet::from([fx.digest.clone()]);
    let res = fx.check_with(&token, &fx.nonce, Some(&other), Some(&fx.box_key), &digests);
    assert!(matches!(res, Err(SealedError::NonceMismatch)));
    Ok(())
}

#[test]
fn refuses_wrong_box_key_hash_in_eat_nonce() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({}))?;
    let digests = BTreeSet::from([fx.digest.clone()]);
    let res = fx.check_with(
        &token,
        &fx.nonce,
        Some(&fx.leaf),
        Some(&[6, 7, 8]),
        &digests,
    );
    assert!(matches!(res, Err(SealedError::NonceMismatch)));
    Ok(())
}

#[test]
fn refuses_eat_nonce_list_containing_non_string() -> TestResult {
    let fx = Fixture::new()?;
    let box_hash = der::sha256_base64url(&fx.box_key);
    let token = fx.token(json!({ "eat_nonce": [fx.nonce, fx.leaf, box_hash, 42] }))?;
    assert!(matches!(fx.check(&token), Err(SealedError::NonceMismatch)));
    Ok(())
}

#[test]
fn refuses_debuggable_box() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({ "dbgstat": "enabled" }))?;
    assert!(matches!(fx.check(&token), Err(SealedError::DebugEnabled)));
    Ok(())
}

#[test]
fn refuses_wrong_swname() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({ "swname": "OTHER_TEE" }))?;
    assert!(matches!(
        fx.check(&token),
        Err(SealedError::WrongSoftwareName)
    ));
    Ok(())
}

#[test]
fn refuses_wrong_issuer() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({ "iss": "https://attacker.example" }))?;
    assert!(matches!(fx.check(&token), Err(SealedError::WrongIssuer)));
    Ok(())
}

#[test]
fn refuses_other_audience() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({ "aud": "https://elsewhere.test" }))?;
    assert!(matches!(fx.check(&token), Err(SealedError::WrongAudience)));
    Ok(())
}

#[test]
fn refuses_aud_list_containing_non_string() -> TestResult {
    let fx = Fixture::new()?;
    let token = fx.token(json!({ "aud": ["https://gateway.test", 42] }))?;
    assert!(matches!(fx.check(&token), Err(SealedError::WrongAudience)));
    Ok(())
}

#[test]
fn refuses_expired_token() -> TestResult {
    let fx = Fixture::new()?;
    let expired = fx.token(json!({ "exp": fx.now_secs() }))?;
    assert!(matches!(fx.check(&expired), Err(SealedError::TokenExpired)));
    Ok(())
}

#[test]
fn refuses_not_yet_valid_token() -> TestResult {
    let fx = Fixture::new()?;
    let future_nbf = fx.token(json!({ "nbf": fx.now_secs() + 61.0 }))?;
    assert!(matches!(
        fx.check(&future_nbf),
        Err(SealedError::TokenNotYetValid)
    ));
    let within_skew = fx.token(json!({ "nbf": fx.now_secs() + 30.0 }))?;
    assert_eq!(fx.check(&within_skew)?, fx.digest);
    Ok(())
}

#[test]
fn refuses_bad_signature() -> TestResult {
    let fx = Fixture::new()?;
    let valid = fx.token(json!({}))?;
    let mut parts = valid.split('.');
    let head = parts.next().ok_or("missing head")?;
    let _body = parts.next().ok_or("missing body")?;
    let sig = parts.next().ok_or("missing sig")?;
    let forged_body = der::base64url_encode(&serde_json::to_vec(&json!({ "iss": ISSUER }))?);
    assert!(matches!(
        fx.check(&format!("{head}.{forged_body}.{sig}")),
        Err(SealedError::InvalidSignature)
    ));
    Ok(())
}

#[test]
fn refuses_unknown_key_id() -> TestResult {
    let fx = Fixture::new()?;
    let unknown_kid = fx.sign(
        &json!({ "alg": "RS256", "kid": "unknown" }),
        &fx.base_claims(),
    )?;
    assert!(matches!(
        fx.check(&unknown_kid),
        Err(SealedError::UnknownKeyId)
    ));
    Ok(())
}

#[test]
fn refuses_unsupported_algorithm_and_malformed_token() -> TestResult {
    let fx = Fixture::new()?;
    let bad_alg = fx.sign(&json!({ "alg": "HS256", "kid": "k1" }), &fx.base_claims())?;
    assert!(matches!(
        fx.check(&bad_alg),
        Err(SealedError::UnsupportedAlgorithm)
    ));
    assert!(matches!(
        fx.check("not.a.valid.jwt"),
        Err(SealedError::MalformedToken)
    ));
    Ok(())
}
