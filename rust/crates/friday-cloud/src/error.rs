use thiserror::Error;

// Display messages omit raw JWT tokens, signatures, and secrets.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum SealedError {
    #[error("{host} is not a sealed Friday server")]
    NotSealedService { host: String },

    #[error("invalid sealed server address")]
    InvalidServiceAddress,

    #[error("could not generate secure random bytes")]
    RandomUnavailable,

    #[error("could not configure TLS client: {detail}")]
    TlsConfig { detail: String },

    #[error("request to {host} failed: {source}")]
    Http {
        host: String,
        #[source]
        source: reqwest::Error,
    },

    #[error("{host} did not prove it is a sealed Friday server (HTTP {status})")]
    AttestationHttpStatus { host: String, status: u16 },

    #[error("{host} did not prove it is a sealed Friday server (invalid response)")]
    InvalidAttestationResponse { host: String },

    #[error("the sealed server's TLS certificate was not seen")]
    MissingTlsLeaf,

    #[error("attestation keys are unavailable")]
    JwksUnavailable,

    #[error("could not read attestation keys from {host} (HTTP {status})")]
    JwksHttpStatus { host: String, status: u16 },

    #[error("could not read attestation keys from {host} (invalid JSON)")]
    InvalidJwksResponse { host: String },

    #[error("sealed server attestation rejected: malformed token")]
    MalformedToken,

    #[error("sealed server attestation rejected: unsupported algorithm")]
    UnsupportedAlgorithm,

    #[error("sealed server attestation rejected: unknown key id")]
    UnknownKeyId,

    #[error("sealed server attestation rejected: signature does not match the attestation keys")]
    InvalidSignature,

    #[error("sealed server attestation rejected: token expired")]
    TokenExpired,

    #[error("sealed server attestation rejected: token not yet valid")]
    TokenNotYetValid,

    #[error("sealed server attestation rejected: wrong issuer")]
    WrongIssuer,

    #[error("sealed server attestation rejected: wrong audience")]
    WrongAudience,

    #[error("sealed server attestation rejected: not Confidential Space")]
    WrongSoftwareName,

    #[error("sealed server attestation rejected: debugging is enabled")]
    DebugEnabled,

    #[error("sealed server attestation rejected: image digest is not a released build")]
    UnreleasedDigest,

    #[error("sealed server attestation rejected: nonce does not match")]
    NonceMismatch,

    #[error("could not wrap the key for the sealed server")]
    WrapFailed,
}
