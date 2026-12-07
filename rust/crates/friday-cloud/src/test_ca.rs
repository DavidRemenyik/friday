use std::sync::{Arc, OnceLock};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use rcgen::{BasicConstraints, CertificateParams, DnType, IsCa, Issuer, KeyPair, SanType};
use rsa::pkcs1v15::SigningKey;
use rsa::pkcs8::EncodePublicKey as _;
use rsa::rand_core::OsRng;
use rsa::sha2::Sha256;
use rsa::traits::PublicKeyParts as _;
use rsa::{RsaPrivateKey, RsaPublicKey};
use rustls::RootCertStore;
use rustls_pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use serde_json::json;

use crate::der;

pub(crate) type SignerFixture = (Arc<SigningKey<Sha256>>, String);
type CachedRsa = (Arc<SigningKey<Sha256>>, String, String, Vec<u8>);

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

fn cached_rsa() -> Result<&'static CachedRsa, Box<dyn std::error::Error>> {
    static KEY: OnceLock<CachedRsa> = OnceLock::new();
    if let Some(existing) = KEY.get() {
        return Ok(existing);
    }
    let private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let public = RsaPublicKey::from(&private);
    let jwks = json!({
        "keys": [{
            "kty": "RSA", "kid": "k1",
            "n": der::base64url_encode(&public.n().to_bytes_be()),
            "e": der::base64url_encode(&public.e().to_bytes_be()),
        }]
    })
    .to_string();
    let pub_der = public.to_public_key_der()?.as_bytes().to_vec();
    let pub_pem = format!(
        "-----BEGIN PUBLIC KEY-----\n{}\n-----END PUBLIC KEY-----\n",
        STANDARD.encode(&pub_der)
    );
    let built = (
        Arc::new(SigningKey::<Sha256>::new(private)),
        jwks,
        pub_pem,
        pub_der,
    );
    Ok(KEY.get_or_init(|| built))
}

pub(crate) fn new_rsa_signer() -> Result<SignerFixture, Box<dyn std::error::Error>> {
    let (signer, jwks, _, _) = cached_rsa()?;
    Ok((Arc::clone(signer), jwks.clone()))
}

#[cfg(feature = "selftest")]
pub(crate) fn cached_box_public_key() -> Option<(String, Vec<u8>)> {
    let (_, _, pem, der) = cached_rsa().ok()?;
    Some((pem.clone(), der.clone()))
}
