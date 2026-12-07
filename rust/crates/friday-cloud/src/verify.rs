use std::cmp::Ordering;
use std::collections::BTreeSet;
use std::time::{SystemTime, UNIX_EPOCH};

use rsa::pkcs1v15::{Signature, VerifyingKey};
use rsa::sha2::Sha256;
use rsa::signature::Verifier as _;
use rsa::{BigUint, RsaPublicKey};
use serde::Deserialize;
use serde_json::{Map, Value};
use url::Url;

use crate::der;
use crate::error::SealedError;

pub const ISSUER: &str = "https://confidentialcomputing.googleapis.com";

pub(crate) const SWNAME: &str = "CONFIDENTIAL_SPACE";
pub(crate) const DBGSTAT: &str = "disabled-since-boot";
const NBF_CLOCK_SKEW_SECS: f64 = 60.0;

#[derive(Debug, Clone, Deserialize)]
pub(crate) struct Jwk {
    #[serde(default)]
    pub(crate) kty: Option<String>,
    #[serde(default)]
    pub(crate) kid: Option<String>,
    #[serde(default)]
    pub(crate) n: Option<String>,
    #[serde(default)]
    pub(crate) e: Option<String>,
}

#[derive(Debug)]
pub(crate) struct VerifyInput<'a> {
    pub(crate) token: &'a str,
    pub(crate) nonce: &'a str,
    pub(crate) leaf: Option<&'a str>,
    pub(crate) public_key: Option<&'a [u8]>,
    pub(crate) audience: &'a Url,
    pub(crate) digests: &'a BTreeSet<String>,
    pub(crate) keys: &'a [Jwk],
    pub(crate) now: SystemTime,
}

// Check order mirrors `SealedCloud.verify` in `Sealed.swift` L109-139.
pub(crate) fn verify_attestation_token(input: &VerifyInput<'_>) -> Result<String, SealedError> {
    let mut parts = input.token.split('.');
    let Some(head_b64) = parts.next() else {
        return Err(SealedError::MalformedToken);
    };
    let Some(body_b64) = parts.next() else {
        return Err(SealedError::MalformedToken);
    };
    let Some(sig_b64) = parts.next() else {
        return Err(SealedError::MalformedToken);
    };
    if parts.next().is_some() {
        return Err(SealedError::MalformedToken);
    }

    let header = decode_jwt_object(head_b64).ok_or(SealedError::MalformedToken)?;
    let claims = decode_jwt_object(body_b64).ok_or(SealedError::MalformedToken)?;
    let sig_bytes = der::base64url_decode(sig_b64).ok_or(SealedError::MalformedToken)?;

    if header.get("alg").and_then(Value::as_str) != Some("RS256") {
        return Err(SealedError::UnsupportedAlgorithm);
    }

    let kid = header.get("kid").and_then(Value::as_str);
    let signed = format!("{head_b64}.{body_b64}");
    verify_rs256_signature(signed.as_bytes(), &sig_bytes, kid, input.keys)?;

    let now_secs = input
        .now
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |duration| duration.as_secs_f64());

    // Sealed.swift L124: strict `expires > time` (no clock skew on exp).
    let Some(expires) = claims.get("exp").and_then(Value::as_f64) else {
        return Err(SealedError::TokenExpired);
    };
    if expires.partial_cmp(&now_secs) != Some(Ordering::Greater) {
        return Err(SealedError::TokenExpired);
    }

    // Sealed.swift L125: +60 s clock skew allowance on nbf only.
    if let Some(not_before) = claims.get("nbf").and_then(Value::as_f64)
        && not_before > now_secs + NBF_CLOCK_SKEW_SECS
    {
        return Err(SealedError::TokenNotYetValid);
    }

    if claims.get("iss").and_then(Value::as_str) != Some(ISSUER) {
        return Err(SealedError::WrongIssuer);
    }

    let expected_aud = trim_single_slash(input.audience.as_str());
    let audiences = string_or_strings(claims.get("aud"));
    if !audiences
        .iter()
        .any(|candidate| trim_single_slash(candidate) == expected_aud)
    {
        return Err(SealedError::WrongAudience);
    }

    if claims.get("swname").and_then(Value::as_str) != Some(SWNAME) {
        return Err(SealedError::WrongSoftwareName);
    }

    if claims.get("dbgstat").and_then(Value::as_str) != Some(DBGSTAT) {
        return Err(SealedError::DebugEnabled);
    }

    let Some(digest) = claims
        .get("submods")
        .and_then(Value::as_object)
        .and_then(|submods| submods.get("container"))
        .and_then(Value::as_object)
        .and_then(|container| container.get("image_digest"))
        .and_then(Value::as_str)
    else {
        return Err(SealedError::UnreleasedDigest);
    };
    if !input.digests.contains(digest) {
        return Err(SealedError::UnreleasedDigest);
    }

    // Sealed.swift L135-137: eat_nonce == [nonce, leaf ?? sha256(""), sha256(publicKey)?].
    let nonces = string_or_strings(claims.get("eat_nonce"));
    let leaf_hash = match input.leaf {
        Some(leaf) => leaf.to_owned(),
        None => der::sha256_base64url(&[]),
    };
    let mut expected = vec![input.nonce.to_owned(), leaf_hash];
    if let Some(public_key) = input.public_key {
        expected.push(der::sha256_base64url(public_key));
    }
    let matches_nonces = nonces.len() == expected.len()
        && nonces
            .iter()
            .zip(expected.iter())
            .all(|(got, want)| *got == want.as_str());
    if !matches_nonces {
        return Err(SealedError::NonceMismatch);
    }

    Ok(digest.to_owned())
}

fn verify_rs256_signature(
    signed: &[u8],
    sig_bytes: &[u8],
    kid: Option<&str>,
    keys: &[Jwk],
) -> Result<(), SealedError> {
    let signature = Signature::try_from(sig_bytes).map_err(|_| SealedError::InvalidSignature)?;
    let mut matched_key = false;

    for jwk in keys {
        if jwk.kty.as_deref() != Some("RSA") {
            continue;
        }
        if let Some(required_kid) = kid
            && jwk.kid.as_deref() != Some(required_kid)
        {
            continue;
        }
        matched_key = true;

        let Some(n_bytes) = jwk.n.as_deref().and_then(der::base64url_decode) else {
            continue;
        };
        let Some(e_bytes) = jwk.e.as_deref().and_then(der::base64url_decode) else {
            continue;
        };
        let Ok(public_key) = RsaPublicKey::new(
            BigUint::from_bytes_be(&n_bytes),
            BigUint::from_bytes_be(&e_bytes),
        ) else {
            continue;
        };
        let verifier = VerifyingKey::<Sha256>::new(public_key);
        if verifier.verify(signed, &signature).is_ok() {
            return Ok(());
        }
    }

    if kid.is_some() && !matched_key {
        Err(SealedError::UnknownKeyId)
    } else {
        Err(SealedError::InvalidSignature)
    }
}

fn decode_jwt_object(segment: &str) -> Option<Map<String, Value>> {
    let bytes = der::base64url_decode(segment)?;
    match serde_json::from_slice::<Value>(&bytes).ok()? {
        Value::Object(map) => Some(map),
        _ => None,
    }
}

fn trim_single_slash(text: &str) -> &str {
    text.strip_suffix('/').unwrap_or(text)
}

fn string_or_strings(value: Option<&Value>) -> Vec<&str> {
    match value {
        Some(Value::Array(items)) => items
            .iter()
            .map(Value::as_str)
            .collect::<Option<Vec<&str>>>()
            .unwrap_or_default(),
        Some(Value::String(single)) => vec![single.as_str()],
        _ => Vec::new(),
    }
}
