pub mod clock;
pub mod download;
pub mod error;
pub mod host;
pub mod index;
mod lifecycle;
mod loader;
pub mod manager;
pub mod permissions;
mod runtime;
pub mod schema;
pub mod selftest;
mod selftest_provider;
mod selftest_refusals;
mod selftest_store;
pub mod services;
pub mod storage;
pub mod validate;

pub use clock::{Clock, MIN_TICK_INTERVAL, ManualClock, SystemClock, TickTracker};
pub use download::{download_verified, fetch_index};
pub use error::PluginError;
pub use host::{PluginBinding, dispatch_host_request};
pub use index::{
    DEFAULT_INDEX_URL, InstalledPlugin, Listing, PlatformDownload, StoreIndex, TargetPlatform,
    parse_index, sha256_hex, verify_sha256,
};
pub use manager::PluginManager;
pub use permissions::{OpPermission, check_permission, required_permission};
pub use schema::convert_schema;
pub use selftest::plugins_selftest;
pub use selftest_store::plugins_store_selftest;
pub use services::{
    AccountCredentials, DefaultHostServices, HandoffRequest, HostServices, ProviderInfo, SpeakerFn,
};
pub use validate::{ValidatedExtension, expected_tool_prefix, validate_describe};
