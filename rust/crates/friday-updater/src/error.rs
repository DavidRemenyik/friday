use std::path::PathBuf;

use thiserror::Error;

#[derive(Debug, Error)]
pub enum UpdaterError {
    #[error("release public key is not embedded in this build")]
    MissingReleaseKey,

    #[error("invalid release public key: {0}")]
    InvalidPublicKey(String),

    #[error("invalid update URL '{0}'")]
    InvalidUrl(String),

    #[error("http client configuration failed: {0}")]
    HttpConfig(String),

    #[error("http request to '{url}' failed: {message}")]
    HttpRequest { url: String, message: String },

    #[error("http request to '{url}' returned status {status}")]
    HttpStatus { url: String, status: u16 },

    #[error("manifest signature invalid: {0}")]
    InvalidManifestSignature(String),

    #[error("manifest invalid: {0}")]
    InvalidManifest(String),

    #[error("invalid version '{0}'")]
    InvalidVersion(String),

    #[error("refusing downgrade from {current} to {candidate}")]
    DowngradeRefused { current: String, candidate: String },

    #[error("already running {current} (latest is {candidate})")]
    AlreadyUpToDate { current: String, candidate: String },

    #[error("artifact for {platform} not present in release manifest")]
    MissingArtifact { platform: String },

    #[error("artifact URL '{url}' rejected: {reason}")]
    RejectedArtifactUrl { url: String, reason: String },

    #[error("download size {actual} bytes exceeds limit of {limit} bytes")]
    OversizedDownload { actual: u64, limit: u64 },

    #[error("download size mismatch: expected {expected} bytes, got {actual} bytes")]
    SizeMismatch { expected: u64, actual: u64 },

    #[error("SHA-256 mismatch: expected {expected}, got {actual}")]
    HashMismatch { expected: String, actual: String },

    #[error("artifact Ed25519 signature invalid: {0}")]
    InvalidArtifactSignature(String),

    #[error("Authenticode verification failed: {0}")]
    AuthenticodeInvalid(String),

    #[error("archive invalid: {0}")]
    InvalidArchive(String),

    #[error("install failed at {path}: {message}")]
    InstallFailed { path: PathBuf, message: String },

    #[error("I/O error at {path}: {source}")]
    Io {
        path: PathBuf,
        #[source]
        source: std::io::Error,
    },
}
