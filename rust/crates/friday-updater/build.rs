use std::env;
use std::fs;
use std::path::PathBuf;
use std::process;

use base64::Engine;
use base64::engine::general_purpose::STANDARD;

const ED25519_SPKI_PREFIX: [u8; 12] = [
    0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00,
];

const INSTALL_SH_PLACEHOLDER_KEY: [u8; 32] = [
    0x10, 0x4c, 0x06, 0x9a, 0xe1, 0x68, 0xdf, 0x54, 0x68, 0xdb, 0x8f, 0x8f, 0x57, 0x20, 0x90, 0xcc,
    0x83, 0x04, 0x81, 0xfa, 0x7c, 0xe6, 0x3f, 0x86, 0x91, 0x53, 0x46, 0x44, 0xf2, 0xc3, 0x81, 0x09,
];

fn main() {
    println!("cargo:rerun-if-env-changed=FRIDAY_RELEASE_PUBKEY");
    println!("cargo:rerun-if-env-changed=FRIDAY_RELEASE_PUBKEY_FILE");

    let is_release = env::var("PROFILE").as_deref() == Ok("release");
    let raw = read_key_input();

    let parsed = if let Some(text) = raw {
        match parse_ed25519_public_key(&text) {
            Ok(bytes) => {
                if is_release && bytes == INSTALL_SH_PLACEHOLDER_KEY {
                    fail(
                        "FRIDAY_RELEASE_PUBKEY matches the placeholder test key from install.sh; \
                         provide the real release Ed25519 public key for release builds",
                    );
                }
                Some(bytes)
            }
            Err(reason) => fail(&format!("invalid FRIDAY_RELEASE_PUBKEY: {reason}")),
        }
    } else {
        if is_release {
            fail(
                "FRIDAY_RELEASE_PUBKEY (or FRIDAY_RELEASE_PUBKEY_FILE) is required for release builds; \
                 generate a keypair with `openssl genpkey -algorithm ED25519 -out release.key && \
                 openssl pkey -in release.key -pubout -out release.pub`",
            );
        }
        None
    };

    let Some(out_dir) = env::var_os("OUT_DIR").map(PathBuf::from) else {
        fail("OUT_DIR is not set");
    };
    let dest = out_dir.join("release_key.rs");
    let code = match parsed {
        Some(bytes) => {
            format!("pub const EMBEDDED_RELEASE_PUBLIC_KEY: Option<[u8; 32]> = Some({bytes:?});\n")
        }
        None => "pub const EMBEDDED_RELEASE_PUBLIC_KEY: Option<[u8; 32]> = None;\n".to_owned(),
    };
    if let Err(err) = fs::write(&dest, code) {
        fail(&format!("failed to write {}: {err}", dest.display()));
    }
}

fn read_key_input() -> Option<String> {
    if let Ok(inline) = env::var("FRIDAY_RELEASE_PUBKEY") {
        let trimmed = inline.trim();
        if !trimmed.is_empty() {
            return Some(trimmed.to_owned());
        }
    }
    if let Ok(path_str) = env::var("FRIDAY_RELEASE_PUBKEY_FILE") {
        let trimmed = path_str.trim();
        if !trimmed.is_empty() {
            println!("cargo:rerun-if-changed={trimmed}");
            match fs::read_to_string(trimmed) {
                Ok(text) => return Some(text),
                Err(err) => fail(&format!(
                    "could not read FRIDAY_RELEASE_PUBKEY_FILE '{trimmed}': {err}"
                )),
            }
        }
    }
    let committed = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR")?)
        .join("../../installer/release-key.pub.pem");
    println!("cargo:rerun-if-changed={}", committed.display());
    fs::read_to_string(committed).ok()
}

fn parse_ed25519_public_key(input: &str) -> Result<[u8; 32], String> {
    let trimmed = input.trim();
    if trimmed.contains("-----BEGIN PUBLIC KEY-----") {
        let mut body = String::new();
        let mut inside = false;
        for line in trimmed.lines() {
            let line = line.trim();
            if line == "-----BEGIN PUBLIC KEY-----" {
                inside = true;
                continue;
            }
            if line == "-----END PUBLIC KEY-----" {
                break;
            }
            if inside {
                body.push_str(line);
            }
        }
        let der = STANDARD
            .decode(body.as_bytes())
            .map_err(|err| format!("PEM base64 decode: {err}"))?;
        return parse_spki_or_raw(&der);
    }

    if trimmed.len() == 64 && trimmed.bytes().all(|b| b.is_ascii_hexdigit()) {
        let raw = hex::decode(trimmed).map_err(|err| format!("hex decode: {err}"))?;
        return raw
            .try_into()
            .map_err(|_| "expected 32 hex bytes".to_owned());
    }

    let decoded = STANDARD
        .decode(trimmed.as_bytes())
        .map_err(|err| format!("base64 decode: {err}"))?;
    parse_spki_or_raw(&decoded)
}

fn parse_spki_or_raw(bytes: &[u8]) -> Result<[u8; 32], String> {
    if let Some(raw) = bytes.strip_prefix(&ED25519_SPKI_PREFIX) {
        return raw.try_into().map_err(|_| {
            format!(
                "expected 32-byte Ed25519 key after SPKI header, got {}",
                raw.len()
            )
        });
    }
    if bytes.len() == 32 {
        return bytes
            .try_into()
            .map_err(|_| "expected 32-byte raw Ed25519 key".to_owned());
    }
    Err(format!(
        "expected Ed25519 SPKI PEM/DER (44 bytes) or raw 32-byte key, got {} bytes",
        bytes.len()
    ))
}

fn fail(message: &str) -> ! {
    println!("cargo:error={message}");
    process::exit(1);
}
