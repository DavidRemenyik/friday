use std::sync::{Arc, Mutex, PoisonError};

use rsa::pkcs1::DecodeRsaPublicKey as _;
use rsa::rand_core::OsRng;
use rsa::sha2::Sha256;
use rsa::{Oaep, RsaPublicKey};
use rustls::client::danger::ServerCertVerifier;
use rustls::{ClientConfig, RootCertStore};
use url::Url;

use crate::der;
use crate::error::SealedError;
use crate::fetch::{CONNECT_TIMEOUT, fetch_attestation};
use crate::pin::{PinState, PinnedVerifier, ReattestFn};
use crate::service::{Attested, SealedService, normalized_host};
use crate::tls;

#[derive(Debug)]
pub struct SealedCloud {
    services: Arc<Vec<SealedService>>,
    jwks: Option<Url>,
    roots: Arc<RootCertStore>,
    state: Arc<Mutex<PinState>>,
    client: reqwest::Client,
    ws_tls_config: Arc<ClientConfig>,
}

impl SealedCloud {
    pub fn new(services: Vec<SealedService>) -> Result<Self, SealedError> {
        Self::with_jwks(services, None)
    }

    pub fn with_jwks(services: Vec<SealedService>, jwks: Option<Url>) -> Result<Self, SealedError> {
        Self::build(services, jwks, tls::default_root_store())
    }

    #[cfg(any(test, feature = "selftest"))]
    pub(crate) fn with_test_roots(
        services: Vec<SealedService>,
        jwks: Option<Url>,
        roots: RootCertStore,
    ) -> Result<Self, SealedError> {
        Self::build(services, jwks, roots)
    }

    fn build(
        services: Vec<SealedService>,
        jwks: Option<Url>,
        roots: RootCertStore,
    ) -> Result<Self, SealedError> {
        let services = Arc::new(services);
        let roots = Arc::new(roots);
        let state = Arc::new(Mutex::new(PinState::default()));

        let inner_verifier = tls::build_webpki_verifier(&roots)?;
        let jwks_for_cb = jwks.clone();
        let roots_for_cb = Arc::clone(&roots);

        let reattest: ReattestFn = Arc::new(move |service: &SealedService| {
            let service = service.clone();
            let jwks_opt = jwks_for_cb.clone();
            let roots_arc = Arc::clone(&roots_for_cb);
            std::thread::spawn(move || {
                let runtime = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                    .ok()?;
                runtime
                    .block_on(fetch_attestation(&service, jwks_opt.as_ref(), &roots_arc))
                    .ok()
                    .and_then(|attested| attested.leaf().map(ToOwned::to_owned))
            })
            .join()
            .ok()
            .flatten()
        });

        let pinned_verifier: Arc<dyn ServerCertVerifier> = Arc::new(PinnedVerifier::new(
            inner_verifier,
            Arc::clone(&services),
            Arc::clone(&state),
            reattest,
        ));
        let tls_config = tls::build_rustls_config(Arc::clone(&pinned_verifier))?;
        let ws_tls_config = Arc::new(tls::build_websocket_rustls_config(pinned_verifier)?);

        // Only HTTP client exposed by this crate; every sealed HTTPS host is TLS-pinned.
        let client = reqwest::Client::builder()
            .connect_timeout(CONNECT_TIMEOUT)
            .tls_backend_preconfigured(tls_config)
            .build()
            .map_err(|err| SealedError::TlsConfig {
                detail: err.to_string(),
            })?;

        Ok(Self {
            services,
            jwks,
            roots,
            state,
            client,
            ws_tls_config,
        })
    }

    pub fn client(&self) -> &reqwest::Client {
        &self.client
    }

    pub fn pinned_tls_config(&self) -> Arc<ClientConfig> {
        Arc::clone(&self.ws_tls_config)
    }

    pub fn is_sealed_host(&self, url: &Url) -> bool {
        let Some(host_key) = normalized_host(url) else {
            return false;
        };
        let port = url.port_or_known_default();
        self.services.iter().any(|candidate| {
            candidate.base().scheme() == url.scheme()
                && candidate.host_key().as_deref() == Some(host_key.as_str())
                && candidate.base().port_or_known_default() == port
        })
    }

    // Mirrors `SealedCloud.attest(_:)` in `Sealed.swift` L41-48.
    pub async fn attest(&self, base: &Url) -> Result<Attested, SealedError> {
        let host_key = normalized_host(base);
        let service = self
            .services
            .iter()
            .find(|candidate| {
                candidate.host_key() == host_key && candidate.base().scheme() == base.scheme()
            })
            .ok_or_else(|| SealedError::NotSealedService {
                host: base.host_str().unwrap_or("This server").to_owned(),
            })?;

        let attested = fetch_attestation(service, self.jwks.as_ref(), &self.roots).await?;
        if let (Some(host), Some(leaf)) = (host_key, attested.leaf()) {
            self.state
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .verified
                .insert(host, leaf.to_owned());
        }
        Ok(attested)
    }

    // Mirrors `SealedCloud.wrap(_:for:)` in `Sealed.swift` L50-57.
    pub fn wrap(&self, secret: &[u8], attested: &Attested) -> Result<Vec<u8>, SealedError> {
        let spki = attested.public_key().ok_or(SealedError::WrapFailed)?;
        let pkcs1 = der::rsa_key_from_spki(spki).ok_or(SealedError::WrapFailed)?;
        let public_key =
            RsaPublicKey::from_pkcs1_der(pkcs1).map_err(|_| SealedError::WrapFailed)?;
        public_key
            .encrypt(&mut OsRng, Oaep::new::<Sha256>(), secret)
            .map_err(|_| SealedError::WrapFailed)
    }
}
