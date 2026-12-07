use std::sync::Arc;
use std::time::Duration;

use rustls::{ClientConfig, RootCertStore};
use url::Url;

use crate::error::UpdaterError;

const CONNECT_TIMEOUT: Duration = Duration::from_secs(15);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(180);

pub fn build_http_client() -> Result<reqwest::Client, UpdaterError> {
    #[expect(
        deprecated,
        reason = "ring avoids aws-lc-rs cmake/nasm/perl build requirements on Windows"
    )]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    let tls_config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(|err| UpdaterError::HttpConfig(err.to_string()))?
        .with_root_certificates(roots)
        .with_no_client_auth();

    reqwest::Client::builder()
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(REQUEST_TIMEOUT)
        .redirect(reqwest::redirect::Policy::none())
        .tls_backend_preconfigured(tls_config)
        .build()
        .map_err(|err| UpdaterError::HttpConfig(err.to_string()))
}

pub async fn send_get(
    client: &reqwest::Client,
    url: &Url,
) -> Result<reqwest::Response, UpdaterError> {
    let response =
        client
            .get(url.clone())
            .send()
            .await
            .map_err(|err| UpdaterError::HttpRequest {
                url: url.to_string(),
                message: err.to_string(),
            })?;
    let status = response.status().as_u16();
    if status != 200 {
        return Err(UpdaterError::HttpStatus {
            url: url.to_string(),
            status,
        });
    }
    Ok(response)
}

pub async fn fetch_bounded(
    client: &reqwest::Client,
    url: &Url,
    max_bytes: u64,
) -> Result<Vec<u8>, UpdaterError> {
    let mut response = send_get(client, url).await?;
    if let Some(declared) = response.content_length()
        && declared > max_bytes
    {
        return Err(UpdaterError::OversizedDownload {
            actual: declared,
            limit: max_bytes,
        });
    }
    let mut data = Vec::new();
    let mut total: u64 = 0;
    while let Some(chunk) = response
        .chunk()
        .await
        .map_err(|err| UpdaterError::HttpRequest {
            url: url.to_string(),
            message: err.to_string(),
        })?
    {
        let chunk_len = u64::try_from(chunk.len()).unwrap_or(u64::MAX);
        total = total
            .checked_add(chunk_len)
            .ok_or(UpdaterError::OversizedDownload {
                actual: u64::MAX,
                limit: max_bytes,
            })?;
        if total > max_bytes {
            return Err(UpdaterError::OversizedDownload {
                actual: total,
                limit: max_bytes,
            });
        }
        data.extend_from_slice(&chunk);
    }
    Ok(data)
}
