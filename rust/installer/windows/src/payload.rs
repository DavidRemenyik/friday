use sha2::{Digest, Sha256};

mod generated {
    include!(concat!(env!("OUT_DIR"), "/payload_meta.rs"));
}

pub const ICON_BYTES: &[u8] = include_bytes!("../../../app/icons/icon.ico");

pub use generated::{PAYLOAD_BYTES, PAYLOAD_IS_STUB, PAYLOAD_SHA256, PAYLOAD_VERSION};

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
#[error("payload integrity check failed: expected {expected}, got {actual}")]
pub struct ChecksumError {
    pub expected: String,
    pub actual: String,
}

pub fn compute_sha256(bytes: &[u8]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    hasher.finalize().into()
}

pub fn verify_sha256(bytes: &[u8], expected: &[u8; 32]) -> Result<(), ChecksumError> {
    let actual = compute_sha256(bytes);
    if actual == *expected {
        Ok(())
    } else {
        Err(ChecksumError {
            expected: hex_encode(expected),
            actual: hex_encode(&actual),
        })
    }
}

pub fn verify_embedded_payload() -> Result<&'static [u8], ChecksumError> {
    verify_sha256(PAYLOAD_BYTES, &PAYLOAD_SHA256)?;
    Ok(PAYLOAD_BYTES)
}

fn hex_encode(bytes: &[u8; 32]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(64);
    for byte in bytes {
        if let Some(&hi) = HEX.get(usize::from(byte >> 4)) {
            out.push(char::from(hi));
        }
        if let Some(&lo) = HEX.get(usize::from(byte & 0x0f)) {
            out.push(char::from(lo));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn embedded_payload_matches_build_time_sha256() {
        assert!(verify_embedded_payload().is_ok());
    }

    #[test]
    fn verify_sha256_detects_single_bit_corruption() {
        let data = b"friday-binary-bytes";
        let mut expected = compute_sha256(data);
        assert!(verify_sha256(data, &expected).is_ok());

        expected[0] ^= 0x01;
        let err = verify_sha256(data, &expected);
        assert!(err.is_err());
    }
}
