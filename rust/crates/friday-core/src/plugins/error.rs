use std::path::PathBuf;

use thiserror::Error;

#[derive(Debug, Error)]
pub enum PluginError {
    #[error("invalid store or download URL: {0}")]
    InvalidUrl(String),
    #[error("HTTP client configuration failed: {0}")]
    HttpConfig(String),
    #[error("request to {url} failed: {message}")]
    Http { url: String, message: String },
    #[error("the server answered {status} for {url}")]
    HttpStatus { url: String, status: u16 },
    #[error("invalid store index JSON: {0}")]
    InvalidIndex(String),
    #[error("the download does not match the store's checksum, so nothing was installed")]
    ChecksumMismatch,
    #[error("signature verification failed: {0}")]
    SignatureInvalid(String),
    #[error("invalid archive: {0}")]
    ArchiveInvalid(String),
    #[error("could not install {id}: {message}")]
    AppInstallFailed { id: String, message: String },
    #[error("{id} has no download for this system ({target})")]
    UnsupportedPlatform { id: String, target: String },
    #[error("invalid plugin identifier or version: {0}")]
    InvalidIdentifier(String),
    #[error("could not load {name}: {message}")]
    LibraryLoad { name: String, message: String },
    #[error("{name} has no {symbol} entry")]
    MissingSymbol { name: String, symbol: &'static str },
    #[error("{name}: {message}")]
    DescribeFailed { name: String, message: String },
    #[error("{name} declares a tool without the required prefix '{prefix}': {tool}")]
    InvalidToolPrefix {
        name: String,
        prefix: String,
        tool: String,
    },
    #[error("{name} declares a tool its store listing does not: {tool}")]
    UndeclaredTool { name: String, tool: String },
    #[error("{name} does not declare a tool promised by its store listing: {tool}")]
    MissingListedTool { name: String, tool: String },
    #[error("{name} declares duplicate tool: {tool}")]
    DuplicateTool { name: String, tool: String },
    #[error("{name} uses parts of Friday its store listing does not match")]
    UsesMismatch { name: String },
    #[error("{name} adds instructions that differ from its store listing")]
    InstructionsMismatch { name: String },
    #[error("{name} background tick declaration differs from its store listing")]
    TickMismatch { name: String },
    #[error("legacy v1 host callback slot table is full (max {max})")]
    LegacySlotsExhausted { max: usize },
    #[error("I/O error at {path}: {source}")]
    Io {
        path: PathBuf,
        #[source]
        source: std::io::Error,
    },
    #[error("JSON error at {path}: {source}")]
    Json {
        path: PathBuf,
        #[source]
        source: serde_json::Error,
    },
}
