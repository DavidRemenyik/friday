#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum PlatformError {
    #[error("{what} is not available here: {why}")]
    Unsupported { what: &'static str, why: String },
    #[error("{what} was not allowed")]
    Denied { what: &'static str },
    #[error("{what} failed: {source}")]
    Failed {
        what: &'static str,
        #[source]
        source: Box<dyn std::error::Error + Send + Sync>,
    },
}

impl PlatformError {
    pub fn failed(
        what: &'static str,
        source: impl Into<Box<dyn std::error::Error + Send + Sync>>,
    ) -> Self {
        Self::Failed {
            what,
            source: source.into(),
        }
    }

    pub fn unsupported(what: &'static str, why: impl Into<String>) -> Self {
        Self::Unsupported {
            what,
            why: why.into(),
        }
    }
}
