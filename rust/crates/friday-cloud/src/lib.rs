mod cloud;
mod der;
mod error;
mod fetch;
mod pin;
mod service;
mod tls;
mod verify;

#[cfg(feature = "selftest")]
pub mod selftest;

#[cfg(test)]
mod pinning_tests;
#[cfg(test)]
mod rotation_tests;
#[cfg(all(test, feature = "selftest"))]
mod selftest_tests;
#[cfg(any(test, feature = "selftest"))]
mod test_ca;
#[cfg(any(test, feature = "selftest"))]
mod test_server;
#[cfg(test)]
mod verify_fixture;
#[cfg(test)]
mod verify_tests;

pub use crate::cloud::SealedCloud;
pub use crate::error::SealedError;
pub use crate::service::{Attested, DEFAULT_CONTEXT_URL, DEFAULT_GATEWAY_URL, SealedService};
pub use crate::verify::ISSUER;
