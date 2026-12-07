use std::net::SocketAddr;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use rcgen::{BasicConstraints, CertificateParams, DnType, IsCa, Issuer, KeyPair, SanType};
use rsa::pkcs1v15::SigningKey;
use rsa::rand_core::OsRng;
use rsa::sha2::Sha256;
use rsa::signature::{RandomizedSigner as _, SignatureEncoding as _};
use rsa::traits::PublicKeyParts as _;
use rsa::{RsaPrivateKey, RsaPublicKey};
use rustls::RootCertStore;
use rustls_pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use serde_json::json;
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::TcpListener;
use tokio::sync::oneshot;
use tokio_rustls::TlsAcceptor;
use url::Url;

use crate::der;
use crate::tls;
use crate::verify::ISSUER;

pub(crate) type TestResult = Result<(), Box<dyn std::error::Error>>;
pub(crate) type SignerFixture = (Arc<SigningKey<Sha256>>, String);

pub(crate) struct TestCa {
    issuer: Issuer<'static, KeyPair>,
    pub(crate) roots: RootCertStore,
}

impl TestCa {
    pub(crate) fn new() -> Result<Self, Box<dyn std::error::Error>> {
        let mut params = CertificateParams::new(Vec::new())?;
        params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
        params
            .distinguished_name
            .push(DnType::CommonName, "Friday Test CA");
        let key = KeyPair::generate()?;
        let cert = params.self_signed(&key)?;
        let mut roots = RootCertStore::empty();
        roots.add(cert.der().clone())?;
        Ok(Self {
            issuer: Issuer::new(params, key),
            roots,
        })
    }

    pub(crate) fn issue_localhost(
        &self,
    ) -> Result<(CertificateDer<'static>, PrivateKeyDer<'static>, String), Box<dyn std::error::Error>>
    {
        let mut params = CertificateParams::new(vec!["localhost".to_owned()])?;
        params
            .subject_alt_names
            .push(SanType::IpAddress("127.0.0.1".parse()?));
        let key = KeyPair::generate()?;
        let cert = params.signed_by(&key, &self.issuer)?;
        let der_cert = cert.der().clone();
        let leaf_hash = der::spki_hash(der_cert.as_ref()).ok_or("missing test SPKI hash")?;
        let key_der = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(key.serialize_der()));
        Ok((der_cert, key_der, leaf_hash))
    }
}

pub(crate) struct ServerConfig {
    pub(crate) cert: CertificateDer<'static>,
    pub(crate) key: PrivateKeyDer<'static>,
    pub(crate) leaf_hash: String,
    pub(crate) signer: Arc<SigningKey<Sha256>>,
    pub(crate) digest: String,
    pub(crate) box_pub_pem: String,
    pub(crate) box_pub_der: Vec<u8>,
}

pub(crate) struct AttestServerState {
    pub(crate) acceptor: TlsAcceptor,
    pub(crate) leaf_for_token: String,
    pub(crate) fail_attest: bool,
    pub(crate) health_hits: AtomicUsize,
}

pub(crate) struct LocalSealedServer {
    pub(crate) addr: SocketAddr,
    pub(crate) state: Arc<Mutex<AttestServerState>>,
    stop: Option<oneshot::Sender<()>>,
}

impl Drop for LocalSealedServer {
    fn drop(&mut self) {
        if let Some(tx) = self.stop.take()
            && tx.send(()).is_err()
        {}
    }
}

pub(crate) fn make_acceptor(
    cert: CertificateDer<'static>,
    key: PrivateKeyDer<'static>,
) -> Result<TlsAcceptor, Box<dyn std::error::Error>> {
    let config = rustls::ServerConfig::builder_with_provider(tls::ring_provider())
        .with_safe_default_protocol_versions()?
        .with_no_client_auth()
        .with_single_cert(vec![cert], key)?;
    Ok(TlsAcceptor::from(Arc::new(config)))
}

pub(crate) fn new_rsa_signer() -> Result<SignerFixture, Box<dyn std::error::Error>> {
    let private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let public = RsaPublicKey::from(&private);
    let jwks = json!({
        "keys": [{
            "kty": "RSA",
            "kid": "k1",
            "n": der::base64url_encode(&public.n().to_bytes_be()),
            "e": der::base64url_encode(&public.e().to_bytes_be()),
        }]
    })
    .to_string();
    Ok((Arc::new(SigningKey::<Sha256>::new(private)), jwks))
}

fn http_json(status: &str, body: &str) -> String {
    format!(
        "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    )
}

pub(crate) async fn spawn_jwks_server(
    jwk_json: String,
) -> Result<(Url, oneshot::Sender<()>), Box<dyn std::error::Error>> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    let (stop_tx, mut stop_rx) = oneshot::channel();
    tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = &mut stop_rx => break,
                accepted = listener.accept() => {
                    let Ok((mut sock, _)) = accepted else { break };
                    let resp = http_json("200 OK", &jwk_json);
                    tokio::spawn(async move {
                        let mut buf = [0u8; 2048];
                        if sock.read(&mut buf).await.is_ok() && sock.write_all(resp.as_bytes()).await.is_err() {}
                    });
                }
            }
        }
    });
    Ok((Url::parse(&format!("http://{addr}/jwks"))?, stop_tx))
}

struct Responder {
    base_aud: String,
    digest: String,
    box_pub_pem: String,
    box_pub_der: Vec<u8>,
    signer: Arc<SigningKey<Sha256>>,
    state: Arc<Mutex<AttestServerState>>,
}

impl Responder {
    fn handle(
        &self,
        path: &str,
        fail_attest: bool,
        leaf_for_token: &str,
    ) -> (&'static str, String) {
        if let Some(nonce) = path.strip_prefix("/v1/attest?nonce=") {
            if fail_attest {
                return (
                    "500 Internal Server Error",
                    json!({ "error": "unsealed" }).to_string(),
                );
            }
            let now = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map_or(0, |d| d.as_secs());
            let head = der::base64url_encode(br#"{"alg":"RS256","kid":"k1"}"#);
            let claims = json!({
                "iss": ISSUER,
                "aud": self.base_aud,
                "exp": now + 600,
                "swname": "CONFIDENTIAL_SPACE",
                "dbgstat": "disabled-since-boot",
                "submods": { "container": { "image_digest": self.digest } },
                "eat_nonce": [nonce, leaf_for_token, der::sha256_base64url(&self.box_pub_der)],
            });
            let body_b64 = der::base64url_encode(claims.to_string().as_bytes());
            let signing_input = format!("{head}.{body_b64}");
            let sig = self
                .signer
                .sign_with_rng(&mut OsRng, signing_input.as_bytes());
            let jwt = format!("{signing_input}.{}", der::base64url_encode(&sig.to_bytes()));
            (
                "200 OK",
                json!({ "token": jwt, "publicKey": self.box_pub_pem }).to_string(),
            )
        } else if path == "/health" {
            self.state
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .health_hits
                .fetch_add(1, Ordering::SeqCst);
            ("200 OK", json!({ "ok": true }).to_string())
        } else {
            ("404 Not Found", json!({ "error": "not found" }).to_string())
        }
    }
}

pub(crate) async fn spawn_tls_server(
    cfg: ServerConfig,
) -> Result<LocalSealedServer, Box<dyn std::error::Error>> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    let state = Arc::new(Mutex::new(AttestServerState {
        acceptor: make_acceptor(cfg.cert, cfg.key)?,
        leaf_for_token: cfg.leaf_hash,
        fail_attest: false,
        health_hits: AtomicUsize::new(0),
    }));
    let responder = Arc::new(Responder {
        base_aud: format!("https://127.0.0.1:{}", addr.port()),
        digest: cfg.digest,
        box_pub_pem: cfg.box_pub_pem,
        box_pub_der: cfg.box_pub_der,
        signer: cfg.signer,
        state: Arc::clone(&state),
    });
    let (stop_tx, mut stop_rx) = oneshot::channel();

    tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = &mut stop_rx => break,
                accepted = listener.accept() => {
                    let Ok((tcp, _)) = accepted else { break };
                    let (acceptor, leaf_for_token, fail_attest) = {
                        let guard = responder.state.lock().unwrap_or_else(PoisonError::into_inner);
                        (guard.acceptor.clone(), guard.leaf_for_token.clone(), guard.fail_attest)
                    };
                    let responder = Arc::clone(&responder);
                    tokio::spawn(async move {
                        let Ok(mut stream) = acceptor.accept(tcp).await else { return };
                        let mut buf = [0u8; 4096];
                        let Ok(n) = stream.read(&mut buf).await else { return };
                        let req = String::from_utf8_lossy(buf.get(..n).unwrap_or_default());
                        let path = req.lines().next().and_then(|l| l.split_whitespace().nth(1)).unwrap_or("/");
                        let (status, body) = responder.handle(path, fail_attest, &leaf_for_token);
                        let resp = http_json(status, &body);
                        if stream.write_all(resp.as_bytes()).await.is_ok() && stream.shutdown().await.is_err() {}
                    });
                }
            }
        }
    });

    Ok(LocalSealedServer {
        addr,
        state,
        stop: Some(stop_tx),
    })
}
