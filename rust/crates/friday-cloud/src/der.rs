use base64::Engine as _;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use sha2::{Digest as _, Sha256};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct DerElement<'a> {
    pub(crate) tag: u8,
    pub(crate) whole: &'a [u8],
    pub(crate) body: &'a [u8],
}

// Mirrors `SealedCloud.elements` in `Sealed.swift` L183-201.
pub(crate) fn elements(bytes: &[u8]) -> Option<Vec<DerElement<'_>>> {
    let mut result = Vec::new();
    let mut index: usize = 0;

    while index < bytes.len() {
        let tag = *bytes.get(index)?;
        let len_octet = *bytes.get(index.checked_add(1)?)?;
        let (length, header) = if len_octet < 0x80 {
            (usize::from(len_octet), 2usize)
        } else {
            let count = usize::from(len_octet - 0x80);
            if !(1..=4).contains(&count) {
                return None;
            }
            let len_start = index.checked_add(2)?;
            let len_end = len_start.checked_add(count)?;
            let len_bytes = bytes.get(len_start..len_end)?;
            let mut len_u32: u32 = 0;
            for &b in len_bytes {
                len_u32 = (len_u32 << 8) | u32::from(b);
            }
            let len = usize::try_from(len_u32).ok()?;
            (len, 2usize.checked_add(count)?)
        };

        let body_start = index.checked_add(header)?;
        let end = body_start.checked_add(length)?;
        let whole = bytes.get(index..end)?;
        let body = bytes.get(body_start..end)?;
        result.push(DerElement { tag, whole, body });
        index = end;
    }

    Some(result)
}

// Mirrors `SealedCloud.spkiHash` in `Sealed.swift` L159-165.
pub(crate) fn spki_hash(cert_der: &[u8]) -> Option<String> {
    let outer = elements(cert_der)?.into_iter().next()?;
    let tbs = elements(outer.body)?.into_iter().next()?;
    let fields = elements(tbs.body)?;
    // X.509 v3 certificates start TBSCertificate with explicit [0] version tag (0xA0).
    let offset = usize::from(fields.first().is_some_and(|field| field.tag == 0xA0));
    let spki = fields.get(offset.checked_add(5)?)?;
    Some(sha256_base64url(spki.whole))
}

// Mirrors `SealedCloud.rsaKey(fromSPKI:)` in `Sealed.swift` L203-207.
pub(crate) fn rsa_key_from_spki(spki: &[u8]) -> Option<&[u8]> {
    let outer = elements(spki)?.into_iter().next()?;
    if outer.tag != 0x30 {
        return None;
    }
    let parts = elements(outer.body)?;
    if parts.len() != 2 {
        return None;
    }
    let bit_string = parts.get(1)?;
    if bit_string.tag != 0x03 {
        return None;
    }
    bit_string.body.get(1..)
}

pub(crate) fn pem_body(pem: &str) -> Option<Vec<u8>> {
    let joined: String = pem
        .lines()
        .filter(|line| !line.starts_with("-----"))
        .collect();
    if joined.is_empty() {
        return None;
    }
    STANDARD.decode(joined).ok()
}

pub(crate) fn base64url_encode(bytes: &[u8]) -> String {
    URL_SAFE_NO_PAD.encode(bytes)
}

// Mirrors `SealedCloud.base64URLDecode` in `Sealed.swift` L222-226.
pub(crate) fn base64url_decode(text: &str) -> Option<Vec<u8>> {
    let mut standard = String::with_capacity(text.len().saturating_add(3));
    for ch in text.chars() {
        match ch {
            '-' => standard.push('+'),
            '_' => standard.push('/'),
            other => standard.push(other),
        }
    }
    let pad = (4 - (standard.len() % 4)) % 4;
    for _ in 0..pad {
        standard.push('=');
    }
    STANDARD.decode(standard).ok()
}

pub(crate) fn sha256_base64url(bytes: &[u8]) -> String {
    let digest = Sha256::digest(bytes);
    base64url_encode(&digest)
}
