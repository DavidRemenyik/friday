use std::fs;
use std::sync::Arc;
use std::time::Duration;

use rustls::{ClientConfig, RootCertStore};
use url::Url;

use super::error::PluginError;
use super::index::{StoreIndex, parse_index, verify_sha256};

const CONNECT_TIMEOUT: Duration = Duration::from_secs(15);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(120);
const APP_REQUEST_TIMEOUT: Duration = Duration::from_secs(600);

pub fn build_plugin_http_client() -> Result<reqwest::Client, PluginError> {
    #[expect(
        deprecated,
        reason = "ring avoids aws-lc-rs cmake/nasm/perl build requirements on Windows"
    )]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    let tls_config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(|err| PluginError::HttpConfig(err.to_string()))?
        .with_root_certificates(roots)
        .with_no_client_auth();

    reqwest::Client::builder()
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(REQUEST_TIMEOUT)
        .redirect(reqwest::redirect::Policy::limited(10))
        .tls_backend_preconfigured(tls_config)
        .build()
        .map_err(|err| PluginError::HttpConfig(err.to_string()))
}

pub async fn fetch_bytes(client: &reqwest::Client, address: &str) -> Result<Vec<u8>, PluginError> {
    fetch_bytes_with_timeout(client, address, REQUEST_TIMEOUT).await
}

pub async fn fetch_app_bytes(
    client: &reqwest::Client,
    address: &str,
) -> Result<Vec<u8>, PluginError> {
    fetch_bytes_with_timeout(client, address, APP_REQUEST_TIMEOUT).await
}

async fn fetch_bytes_with_timeout(
    client: &reqwest::Client,
    address: &str,
    timeout: Duration,
) -> Result<Vec<u8>, PluginError> {
    let url = Url::parse(address).map_err(|_| PluginError::InvalidUrl(address.to_owned()))?;
    match url.scheme() {
        "file" => {
            let path = url
                .to_file_path()
                .map_err(|()| PluginError::InvalidUrl(address.to_owned()))?;
            fs::read(&path).map_err(|source| PluginError::Io { path, source })
        }
        "http" | "https" => {
            let response = client
                .get(url)
                .timeout(timeout)
                .send()
                .await
                .map_err(|err| PluginError::Http {
                    url: address.to_owned(),
                    message: err.to_string(),
                })?;
            let status = response.status();
            if status.as_u16() != 200 {
                return Err(PluginError::HttpStatus {
                    url: address.to_owned(),
                    status: status.as_u16(),
                });
            }
            response
                .bytes()
                .await
                .map(|b| b.to_vec())
                .map_err(|err| PluginError::Http {
                    url: address.to_owned(),
                    message: err.to_string(),
                })
        }
        _ => Err(PluginError::InvalidUrl(address.to_owned())),
    }
}

pub async fn fetch_index(
    client: &reqwest::Client,
    address: &str,
) -> Result<StoreIndex, PluginError> {
    let bytes = fetch_bytes(client, address).await?;
    parse_index(&bytes)
}

pub async fn download_verified(
    client: &reqwest::Client,
    address: &str,
    expected_sha256: &str,
) -> Result<Vec<u8>, PluginError> {
    let data = fetch_bytes(client, address).await?;
    verify_sha256(&data, expected_sha256)?;
    Ok(data)
}

pub async fn download_app_verified(
    client: &reqwest::Client,
    address: &str,
    expected_sha256: &str,
) -> Result<Vec<u8>, PluginError> {
    let data = fetch_app_bytes(client, address).await?;
    verify_sha256(&data, expected_sha256)?;
    Ok(data)
}
