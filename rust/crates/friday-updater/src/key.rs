use base64::Engine;
use base64::engine::general_purpose::STANDARD;
use ring::signature::{ED25519, UnparsedPublicKey};

use crate::error::UpdaterError;

const ED25519_SPKI_PREFIX: [u8; 12] = [
    0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00,
];
pub const ED25519_PUBLIC_KEY_LEN: usize = 32;
pub const ED25519_SIGNATURE_LEN: usize = 64;

include!(concat!(env!("OUT_DIR"), "/release_key.rs"));

#[derive(Clone, PartialEq, Eq)]
pub struct ReleasePublicKey([u8; ED25519_PUBLIC_KEY_LEN]);

impl std::fmt::Debug for ReleasePublicKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_tuple("ReleasePublicKey")
            .field(&hex::encode(self.0))
            .finish()
    }
}

impl ReleasePublicKey {
    pub fn embedded() -> Result<Self, UpdaterError> {
        EMBEDDED_RELEASE_PUBLIC_KEY
            .map(Self)
            .ok_or(UpdaterError::MissingReleaseKey)
    }

    pub const fn from_bytes(bytes: [u8; ED25519_PUBLIC_KEY_LEN]) -> Self {
        Self(bytes)
    }

    pub fn from_spki_pem(pem: &str) -> Result<Self, UpdaterError> {
        let mut body = String::new();
        let mut inside = false;
        for line in pem.lines() {
            let trimmed = line.trim();
            if trimmed == "-----BEGIN PUBLIC KEY-----" {
                inside = true;
                continue;
            }
            if trimmed == "-----END PUBLIC KEY-----" {
                break;
            }
            if inside {
                body.push_str(trimmed);
            }
        }
        if body.is_empty() {
            return Err(UpdaterError::InvalidPublicKey(
                "missing PEM PUBLIC KEY block".to_owned(),
            ));
        }
        let der = STANDARD
            .decode(body.as_bytes())
            .map_err(|err| UpdaterError::InvalidPublicKey(format!("base64 decode: {err}")))?;
        Self::from_spki_der(&der)
    }

    pub fn from_spki_der(der: &[u8]) -> Result<Self, UpdaterError> {
        let Some(raw) = der.strip_prefix(&ED25519_SPKI_PREFIX) else {
            return Err(UpdaterError::InvalidPublicKey(
                "not an Ed25519 SubjectPublicKeyInfo key".to_owned(),
            ));
        };
        let bytes: [u8; ED25519_PUBLIC_KEY_LEN] = raw.try_into().map_err(|_| {
            UpdaterError::InvalidPublicKey(format!(
                "expected {ED25519_PUBLIC_KEY_LEN} raw Ed25519 bytes, got {}",
                raw.len()
            ))
        })?;
        Ok(Self(bytes))
    }

    pub fn to_spki_pem(&self) -> String {
        let mut der = Vec::with_capacity(ED25519_SPKI_PREFIX.len() + ED25519_PUBLIC_KEY_LEN);
        der.extend_from_slice(&ED25519_SPKI_PREFIX);
        der.extend_from_slice(&self.0);
        let b64 = STANDARD.encode(der);
        format!("-----BEGIN PUBLIC KEY-----\n{b64}\n-----END PUBLIC KEY-----\n")
    }

    pub const fn as_bytes(&self) -> &[u8; ED25519_PUBLIC_KEY_LEN] {
        &self.0
    }

    pub fn verify_manifest(
        &self,
        manifest_bytes: &[u8],
        signature: &[u8],
    ) -> Result<(), UpdaterError> {
        self.verify_raw(manifest_bytes, signature)
            .map_err(UpdaterError::InvalidManifestSignature)
    }

    pub fn verify_artifact(
        &self,
        artifact_bytes: &[u8],
        signature: &[u8],
    ) -> Result<(), UpdaterError> {
        self.verify_raw(artifact_bytes, signature)
            .map_err(UpdaterError::InvalidArtifactSignature)
    }

    fn verify_raw(&self, message: &[u8], signature: &[u8]) -> Result<(), String> {
        if signature.len() != ED25519_SIGNATURE_LEN {
            return Err(format!(
                "expected {ED25519_SIGNATURE_LEN}-byte Ed25519 signature, got {} bytes",
                signature.len()
            ));
        }
        let verifier = UnparsedPublicKey::new(&ED25519, &self.0);
        verifier
            .verify(message, signature)
            .map_err(|_| "Ed25519 signature verification failed".to_owned())
    }
}
