use std::collections::BTreeSet;
use std::sync::OnceLock;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use rsa::pkcs1v15::SigningKey;
use rsa::rand_core::OsRng;
use rsa::sha2::Sha256;
use rsa::signature::{RandomizedSigner as _, SignatureEncoding as _};
use rsa::traits::PublicKeyParts as _;
use rsa::{RsaPrivateKey, RsaPublicKey};
use serde_json::{Map, Value, json};
use url::Url;

use crate::der;
use crate::error::SealedError;
use crate::verify::{ISSUER, Jwk, VerifyInput, verify_attestation_token};

pub(crate) struct Fixture {
    pub(crate) audience: Url,
    pub(crate) digest: String,
    pub(crate) nonce: String,
    pub(crate) leaf: String,
    pub(crate) box_key: Vec<u8>,
    signer: SigningKey<Sha256>,
    keys: Vec<Jwk>,
    now: SystemTime,
}

fn shared_key() -> Result<&'static (SigningKey<Sha256>, Jwk), Box<dyn std::error::Error>> {
    static KEY: OnceLock<(SigningKey<Sha256>, Jwk)> = OnceLock::new();
    if let Some(existing) = KEY.get() {
        return Ok(existing);
    }
    let private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let public = RsaPublicKey::from(&private);
    let jwk = Jwk {
        kty: Some("RSA".to_owned()),
        kid: Some("k1".to_owned()),
        n: Some(der::base64url_encode(&public.n().to_bytes_be())),
        e: Some(der::base64url_encode(&public.e().to_bytes_be())),
    };
    let pair = (SigningKey::<Sha256>::new(private), jwk);
    Ok(KEY.get_or_init(|| pair))
}

impl Fixture {
    pub(crate) fn new() -> Result<Self, Box<dyn std::error::Error>> {
        let (signer, jwk) = shared_key()?;
        Ok(Self {
            audience: Url::parse("https://gateway.test")?,
            digest: format!("sha256:{}", "c".repeat(64)),
            nonce: der::base64url_encode(&[1u8; 32]),
            leaf: der::base64url_encode(&[2u8; 32]),
            box_key: vec![3, 4, 5],
            signer: signer.clone(),
            keys: vec![jwk.clone()],
            now: UNIX_EPOCH + Duration::from_secs(1_800_000_000),
        })
    }

    pub(crate) fn base_claims(&self) -> Map<String, Value> {
        let exp = self.now_secs() + 600.0;
        let box_hash = der::sha256_base64url(&self.box_key);
        match json!({
            "iss": ISSUER,
            "aud": "https://gateway.test",
            "exp": exp,
            "swname": "CONFIDENTIAL_SPACE",
            "dbgstat": "disabled-since-boot",
            "submods": { "container": { "image_digest": self.digest } },
            "eat_nonce": [self.nonce, self.leaf, box_hash],
        }) {
            Value::Object(map) => map,
            _ => Map::new(),
        }
    }

    pub(crate) fn sign(
        &self,
        header: &Value,
        claims: &Map<String, Value>,
    ) -> Result<String, Box<dyn std::error::Error>> {
        let head = der::base64url_encode(&serde_json::to_vec(header)?);
        let body = der::base64url_encode(&serde_json::to_vec(claims)?);
        let signing_input = format!("{head}.{body}");
        let sig = self
            .signer
            .sign_with_rng(&mut OsRng, signing_input.as_bytes());
        Ok(format!(
            "{signing_input}.{}",
            der::base64url_encode(&sig.to_bytes())
        ))
    }

    pub(crate) fn token(&self, overrides: Value) -> Result<String, Box<dyn std::error::Error>> {
        let mut claims = self.base_claims();
        if let Value::Object(map) = overrides {
            claims.extend(map);
        }
        self.sign(&json!({ "alg": "RS256", "kid": "k1" }), &claims)
    }

    pub(crate) fn check_with(
        &self,
        token: &str,
        nonce: &str,
        leaf: Option<&str>,
        box_key: Option<&[u8]>,
        digests: &BTreeSet<String>,
    ) -> Result<String, SealedError> {
        verify_attestation_token(&VerifyInput {
            token,
            nonce,
            leaf,
            public_key: box_key,
            audience: &self.audience,
            digests,
            keys: &self.keys,
            now: self.now,
        })
    }

    pub(crate) fn check(&self, token: &str) -> Result<String, SealedError> {
        let digests = BTreeSet::from([self.digest.clone()]);
        self.check_with(
            token,
            &self.nonce,
            Some(&self.leaf),
            Some(&self.box_key),
            &digests,
        )
    }

    pub(crate) fn now_secs(&self) -> f64 {
        self.now
            .duration_since(UNIX_EPOCH)
            .map_or(0.0, |d| d.as_secs_f64())
    }
}
