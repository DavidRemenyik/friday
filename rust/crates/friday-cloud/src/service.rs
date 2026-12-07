use std::collections::BTreeSet;

use url::Url;

pub const DEFAULT_GATEWAY_URL: &str = "https://gateway.friday.vastveit.dev";
pub const DEFAULT_CONTEXT_URL: &str = "https://context.friday.vastveit.dev";

// Embedded directly from the single source of truth written by `server/deploy-box.sh`.
const RELEASED_GATEWAY_TXT: &str =
    include_str!("../../../../FridayChat/Sources/FridayChat/Released/gateway.txt");
const RELEASED_CONTEXT_TXT: &str =
    include_str!("../../../../FridayChat/Sources/FridayChat/Released/context.txt");

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SealedService {
    base: Url,
    digests: BTreeSet<String>,
}

impl SealedService {
    pub fn new(base: Url, digests: BTreeSet<String>) -> Self {
        Self { base, digests }
    }

    #[expect(clippy::missing_panics_doc, reason = "constant HTTPS URL")]
    pub fn default_gateway() -> Self {
        #[expect(clippy::expect_used, reason = "constant HTTPS URL")]
        let base = Url::parse(DEFAULT_GATEWAY_URL).expect("valid DEFAULT_GATEWAY_URL");
        Self::new(base, Self::released_gateway())
    }

    #[expect(clippy::missing_panics_doc, reason = "constant HTTPS URL")]
    pub fn default_context() -> Self {
        #[expect(clippy::expect_used, reason = "constant HTTPS URL")]
        let base = Url::parse(DEFAULT_CONTEXT_URL).expect("valid DEFAULT_CONTEXT_URL");
        Self::new(base, Self::released_context())
    }

    pub fn base(&self) -> &Url {
        &self.base
    }

    pub fn digests(&self) -> &BTreeSet<String> {
        &self.digests
    }

    pub fn released(name: &str) -> BTreeSet<String> {
        match name {
            "gateway" => Self::released_gateway(),
            "context" => Self::released_context(),
            _ => BTreeSet::new(),
        }
    }

    pub fn released_gateway() -> BTreeSet<String> {
        Self::parse_released(RELEASED_GATEWAY_TXT)
    }

    pub fn released_context() -> BTreeSet<String> {
        Self::parse_released(RELEASED_CONTEXT_TXT)
    }

    // Mirrors `SealedService.released` in `Sealed.swift` L17: prefix + exact char count 71.
    pub(crate) fn parse_released(text: &str) -> BTreeSet<String> {
        text.lines()
            .filter(|line| line.starts_with("sha256:") && line.chars().count() == 71)
            .map(ToOwned::to_owned)
            .collect()
    }

    pub(crate) fn host_key(&self) -> Option<String> {
        normalized_host(&self.base)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Attested {
    digest: String,
    public_key: Option<Vec<u8>>,
    leaf: Option<String>,
}

impl Attested {
    pub(crate) fn new(digest: String, public_key: Option<Vec<u8>>, leaf: Option<String>) -> Self {
        Self {
            digest,
            public_key,
            leaf,
        }
    }

    pub fn digest(&self) -> &str {
        &self.digest
    }

    pub fn public_key(&self) -> Option<&[u8]> {
        self.public_key.as_deref()
    }

    pub fn leaf(&self) -> Option<&str> {
        self.leaf.as_deref()
    }
}

pub(crate) fn normalized_host(url: &Url) -> Option<String> {
    let host = url.host_str()?;
    Some(normalize_host_str(host))
}

pub(crate) fn normalize_host_str(host: &str) -> String {
    let stripped = host
        .strip_prefix('[')
        .and_then(|rest| rest.strip_suffix(']'))
        .unwrap_or(host);
    stripped.to_ascii_lowercase()
}
