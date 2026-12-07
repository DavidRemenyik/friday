use std::fmt;
use std::sync::{Arc, Mutex, PoisonError};

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::client::{Resumption, WebPkiServerVerifier};
use rustls::crypto::CryptoProvider;
use rustls::{
    CertificateError, ClientConfig, DigitallySignedStruct, OtherError, RootCertStore,
    SignatureScheme,
};
use rustls_pki_types::{CertificateDer, ServerName, UnixTime};

use crate::der;
use crate::error::SealedError;

#[derive(Debug)]
struct PinRejected(&'static str);

impl fmt::Display for PinRejected {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.0)
    }
}

impl std::error::Error for PinRejected {}

pub(crate) fn pin_error(reason: &'static str) -> rustls::Error {
    rustls::Error::InvalidCertificate(CertificateError::Other(OtherError(Arc::new(PinRejected(
        reason,
    )))))
}

#[expect(
    deprecated,
    reason = "ring avoids aws-lc-rs cmake/nasm/perl build requirements on Windows"
)]
pub(crate) fn ring_provider() -> Arc<CryptoProvider> {
    Arc::new(rustls::crypto::ring::default_provider())
}

pub(crate) fn default_root_store() -> RootCertStore {
    RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned())
}

pub(crate) fn build_webpki_verifier(
    roots: &Arc<RootCertStore>,
) -> Result<Arc<dyn ServerCertVerifier>, SealedError> {
    let verifier = WebPkiServerVerifier::builder_with_provider(Arc::clone(roots), ring_provider())
        .build()
        .map_err(|err| SealedError::TlsConfig {
            detail: err.to_string(),
        })?;
    Ok(verifier)
}

pub(crate) fn build_rustls_config(
    verifier: Arc<dyn ServerCertVerifier>,
) -> Result<ClientConfig, SealedError> {
    build_rustls_config_with_alpn(verifier, vec![b"h2".to_vec(), b"http/1.1".to_vec()])
}

pub(crate) fn build_websocket_rustls_config(
    verifier: Arc<dyn ServerCertVerifier>,
) -> Result<ClientConfig, SealedError> {
    build_rustls_config_with_alpn(verifier, vec![b"http/1.1".to_vec()])
}

fn build_rustls_config_with_alpn(
    verifier: Arc<dyn ServerCertVerifier>,
    alpn: Vec<Vec<u8>>,
) -> Result<ClientConfig, SealedError> {
    let mut config = ClientConfig::builder_with_provider(ring_provider())
        .with_safe_default_protocol_versions()
        .map_err(|err| SealedError::TlsConfig {
            detail: err.to_string(),
        })?
        .dangerous()
        .with_custom_certificate_verifier(verifier)
        .with_no_client_auth();
    config.alpn_protocols = alpn;
    // Disable TLS session resumption so every new connection verifies the server leaf SPKI.
    config.resumption = Resumption::disabled();
    Ok(config)
}

pub(crate) fn build_plain_rustls_config(
    roots: &Arc<RootCertStore>,
) -> Result<ClientConfig, SealedError> {
    let verifier = build_webpki_verifier(roots)?;
    build_rustls_config(verifier)
}

// Mirrors `LeafWatch` in `Sealed.swift` L235-250.
#[derive(Debug)]
pub(crate) struct LeafWatch {
    inner: Arc<dyn ServerCertVerifier>,
    leaf: Arc<Mutex<Option<String>>>,
}

impl LeafWatch {
    pub(crate) fn new(inner: Arc<dyn ServerCertVerifier>) -> (Self, Arc<Mutex<Option<String>>>) {
        let leaf = Arc::new(Mutex::new(None));
        (
            Self {
                inner,
                leaf: Arc::clone(&leaf),
            },
            leaf,
        )
    }
}

impl ServerCertVerifier for LeafWatch {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        ocsp_response: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        self.inner.verify_server_cert(
            end_entity,
            intermediates,
            server_name,
            ocsp_response,
            now,
        )?;
        let hash = der::spki_hash(end_entity.as_ref())
            .ok_or_else(|| pin_error("could not extract server SPKI hash"))?;
        *self.leaf.lock().unwrap_or_else(PoisonError::into_inner) = Some(hash);
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.inner.verify_tls12_signature(message, cert, dss)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.inner.verify_tls13_signature(message, cert, dss)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.inner.supported_verify_schemes()
    }
}
