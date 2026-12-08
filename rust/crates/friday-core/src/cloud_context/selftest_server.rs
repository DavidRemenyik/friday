use std::sync::{Arc, Mutex, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use base64::Engine as _;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use rsa::pkcs1v15::SigningKey;
use rsa::pkcs8::EncodePublicKey as _;
use rsa::rand_core::OsRng;
use rsa::sha2::Sha256;
use rsa::signature::{RandomizedSigner as _, SignatureEncoding as _};
use rsa::traits::PublicKeyParts as _;
use rsa::{Oaep, RsaPrivateKey, RsaPublicKey};
use serde_json::{Value, json};
use sha2::Digest as _;
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::TcpListener;
use tokio::sync::oneshot;

use super::selftest_routes::{VaultState, route_authed};

pub(super) const TEST_DIGEST: &str =
    "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

struct MockContextServer {
    base_url: String,
    uid: String,
    signer: SigningKey<Sha256>,
    jwk_json: String,
    box_key: RsaPrivateKey,
    box_pub_pem: String,
    box_pub_der: Vec<u8>,
    vault: Mutex<VaultState>,
}

pub(super) struct RunningContextServer {
    pub(super) base_url: String,
    state: Arc<MockContextServer>,
    stop: Option<oneshot::Sender<()>>,
}

impl RunningContextServer {
    pub(super) fn drop_ram_key(&self) {
        self.state
            .vault
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .vault_key = None;
    }
}

impl Drop for RunningContextServer {
    fn drop(&mut self) {
        if let Some(tx) = self.stop.take() {
            let _stopped = tx.send(());
        }
    }
}

pub(super) async fn start_mock_context(uid: &str) -> Result<RunningContextServer, String> {
    let listener = TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| e.to_string())?;
    let addr = listener.local_addr().map_err(|e| e.to_string())?;
    let base_url = format!("http://{addr}");
    let sign_priv = RsaPrivateKey::new(&mut OsRng, 2048).map_err(|e| e.to_string())?;
    let sign_pub = RsaPublicKey::from(&sign_priv);
    let jwk_json = json!({
        "keys": [{
            "kty": "RSA",
            "kid": "k1",
            "n": URL_SAFE_NO_PAD.encode(sign_pub.n().to_bytes_be()),
            "e": URL_SAFE_NO_PAD.encode(sign_pub.e().to_bytes_be()),
        }]
    })
    .to_string();
    let box_key = RsaPrivateKey::new(&mut OsRng, 2048).map_err(|e| e.to_string())?;
    let box_pub = RsaPublicKey::from(&box_key);
    let box_pub_der = box_pub
        .to_public_key_der()
        .map_err(|e| e.to_string())?
        .into_vec();
    let box_pub_pem = format!(
        "-----BEGIN PUBLIC KEY-----\n{}\n-----END PUBLIC KEY-----\n",
        STANDARD.encode(&box_pub_der)
    );

    let state = Arc::new(MockContextServer {
        base_url: base_url.clone(),
        uid: uid.to_owned(),
        signer: SigningKey::new(sign_priv),
        jwk_json,
        box_key,
        box_pub_pem,
        box_pub_der,
        vault: Mutex::new(VaultState::default()),
    });
    let (stop_tx, mut stop_rx) = oneshot::channel();
    let srv = Arc::clone(&state);
    tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = &mut stop_rx => break,
                accepted = listener.accept() => {
                    let Ok((sock, _)) = accepted else { break };
                    let s = Arc::clone(&srv);
                    tokio::spawn(async move { handle_conn(sock, s).await });
                }
            }
        }
    });
    Ok(RunningContextServer {
        base_url,
        state,
        stop: Some(stop_tx),
    })
}

async fn handle_conn(mut sock: tokio::net::TcpStream, srv: Arc<MockContextServer>) {
    let Ok((method, target, auth, body)) = read_http_request(&mut sock).await else {
        return;
    };
    let (status, content_type, resp_body) = route(&srv, &method, &target, &auth, &body);
    let header = format!(
        "HTTP/1.1 {status}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        resp_body.len()
    );
    if sock.write_all(header.as_bytes()).await.is_ok() {
        let _w = sock.write_all(&resp_body).await;
    }
}

async fn read_http_request(
    sock: &mut tokio::net::TcpStream,
) -> Result<(String, String, String, Vec<u8>), ()> {
    let mut buf = Vec::new();
    let mut chunk = [0u8; 4096];
    let header_end = loop {
        let n = sock.read(&mut chunk).await.map_err(|_| ())?;
        if n == 0 {
            return Err(());
        }
        buf.extend_from_slice(chunk.get(..n).unwrap_or_default());
        if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break pos + 4;
        }
    };
    let head = String::from_utf8_lossy(buf.get(..header_end).unwrap_or_default()).into_owned();
    let mut lines = head.lines();
    let req_line = lines.next().ok_or(())?;
    let mut parts = req_line.split_whitespace();
    let method = parts.next().ok_or(())?.to_owned();
    let target = parts.next().ok_or(())?.to_owned();
    let mut content_len = 0usize;
    let mut auth = String::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            if k.eq_ignore_ascii_case("content-length") {
                content_len = v.trim().parse().unwrap_or(0);
            } else if k.eq_ignore_ascii_case("authorization") {
                auth = v.trim().to_owned();
            }
        }
    }
    while buf.len() < header_end + content_len {
        let n = sock.read(&mut chunk).await.map_err(|_| ())?;
        if n == 0 {
            break;
        }
        buf.extend_from_slice(chunk.get(..n).unwrap_or_default());
    }
    let body = buf
        .get(header_end..header_end + content_len)
        .unwrap_or_default()
        .to_vec();
    Ok((method, target, auth, body))
}

fn route(
    srv: &MockContextServer,
    method: &str,
    target: &str,
    auth: &str,
    body: &[u8],
) -> (&'static str, &'static str, Vec<u8>) {
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    if method == "GET" && path == "/test/jwks" {
        return (
            "200 OK",
            "application/json",
            srv.jwk_json.as_bytes().to_vec(),
        );
    }
    if method == "GET" && path == "/v1/attest" {
        let nonce = query
            .split('&')
            .find_map(|kv| kv.strip_prefix("nonce="))
            .unwrap_or("");
        let token = sign_attestation(srv, nonce);
        let reply = json!({
            "token": token,
            "publicKey": srv.box_pub_pem,
            "imageDigest": TEST_DIGEST
        });
        return ("200 OK", "application/json", reply.to_string().into_bytes());
    }
    let mut v = srv.vault.lock().unwrap_or_else(PoisonError::into_inner);
    if method == "PUT" && path == "/v1/context/key" {
        let Ok(json_body) = serde_json::from_slice::<Value>(body) else {
            return ("400 Bad Request", "application/json", b"{}".to_vec());
        };
        let Some(wrapped_b64) = json_body.get("wrapped").and_then(Value::as_str) else {
            return ("400 Bad Request", "application/json", b"{}".to_vec());
        };
        let Ok(wrapped) = STANDARD.decode(wrapped_b64) else {
            return ("400 Bad Request", "application/json", b"{}".to_vec());
        };
        let Ok(plain) = srv.box_key.decrypt(Oaep::new::<Sha256>(), &wrapped) else {
            return ("400 Bad Request", "application/json", b"{}".to_vec());
        };
        if plain.len() != 32 {
            return ("400 Bad Request", "application/json", b"{}".to_vec());
        }
        let mut key = [0u8; 32];
        key.copy_from_slice(&plain);
        v.vault_key = Some(key);
        return ("200 OK", "application/json", b"{\"ok\":true}".to_vec());
    }
    if method == "DELETE" && path == "/v1/context" {
        *v = VaultState::default();
        return ("200 OK", "application/json", b"{\"ok\":true}".to_vec());
    }
    let Some(key) = v.vault_key else {
        return (
            "409 Conflict",
            "application/json",
            b"{\"error\":{\"message\":\"key not loaded\"}}".to_vec(),
        );
    };
    route_authed(&mut v, &srv.uid, key, method, path, auth, body)
}

fn sign_attestation(srv: &MockContextServer, nonce: &str) -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64());
    let header = URL_SAFE_NO_PAD.encode(json!({ "alg": "RS256", "kid": "k1" }).to_string());
    let empty_hash = URL_SAFE_NO_PAD.encode(Sha256::digest([]));
    let pub_hash = URL_SAFE_NO_PAD.encode(Sha256::digest(&srv.box_pub_der));
    let claims = json!({
        "iss": friday_cloud::ISSUER, "aud": srv.base_url, "exp": now + 300.0, "nbf": now - 5.0,
        "swname": "CONFIDENTIAL_SPACE", "dbgstat": "disabled-since-boot",
        "eat_nonce": [nonce, empty_hash, pub_hash],
        "submods": { "container": { "image_digest": TEST_DIGEST } }
    });
    let signing_input = format!("{header}.{}", URL_SAFE_NO_PAD.encode(claims.to_string()));
    let sig = srv
        .signer
        .sign_with_rng(&mut OsRng, signing_input.as_bytes());
    format!("{signing_input}.{}", URL_SAFE_NO_PAD.encode(sig.to_bytes()))
}
