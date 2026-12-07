use std::time::Duration;

use serde_json::Value;
use url::Url;

use super::error::ProviderError;
use super::http::{EventStream, SseLines, check_http, check_stream_http};
use super::types::ProviderSnapshot;
use super::url_policy::resolve_model;

fn build_request(
    http: &reqwest::Client,
    snapshot: &ProviderSnapshot,
    model: &str,
    method: &str,
    body: &Value,
    timeout: Duration,
) -> Result<reqwest::RequestBuilder, ProviderError> {
    if snapshot.gemini_key.is_empty() {
        return Err(ProviderError::new(
            "Add a Gemini API key in Account settings.",
        ));
    }
    let resolved = resolve_model(model, snapshot);
    let base = snapshot.gemini_base.trim_end_matches('/');
    let url = Url::parse(&format!("{base}/v1beta/models/{resolved}:{method}"))
        .map_err(|_| ProviderError::new("Invalid Gemini endpoint"))?;
    let payload = serde_json::to_vec(body)
        .map_err(|err| ProviderError::new(format!("Could not encode Gemini request: {err}")))?;
    Ok(http
        .post(url)
        .timeout(timeout)
        .header("x-goog-api-key", snapshot.gemini_key.expose())
        .header(reqwest::header::CONTENT_TYPE, "application/json")
        .body(payload))
}

pub async fn generate(
    http: &reqwest::Client,
    snapshot: &ProviderSnapshot,
    model: &str,
    body: &Value,
    timeout: Duration,
) -> Result<Value, ProviderError> {
    let request = build_request(http, snapshot, model, "generateContent", body, timeout)?;
    let response = request
        .send()
        .await
        .map_err(|err| ProviderError::new(format!("Gemini request failed: {err}")))?;
    let status = response.status().as_u16();
    let data = response
        .bytes()
        .await
        .map(|b| b.to_vec())
        .map_err(|err| ProviderError::new(format!("Gemini response read failed: {err}")))?;
    check_http(status, &data, "Gemini")?;
    let reply: Value = serde_json::from_slice(&data)
        .map_err(|_| ProviderError::new("Gemini returned an unreadable reply"))?;
    if let Some(err) = reply.get("error").and_then(Value::as_object) {
        let msg = err
            .get("message")
            .and_then(Value::as_str)
            .unwrap_or("Gemini request failed");
        return Err(ProviderError::new(msg));
    }
    Ok(reply)
}

pub fn stream(
    http: reqwest::Client,
    snapshot: ProviderSnapshot,
    model: String,
    body: Value,
    timeout: Duration,
) -> EventStream {
    EventStream::spawn(move |tx| async move {
        let request = match build_request(
            &http,
            &snapshot,
            &model,
            "streamGenerateContent?alt=sse",
            &body,
            timeout,
        ) {
            Ok(req) => req,
            Err(err) => {
                let _sent = tx.send(Err(err)).await;
                return;
            }
        };
        let response = match request.send().await {
            Ok(resp) => resp,
            Err(err) => {
                let _sent = tx
                    .send(Err(ProviderError::new(format!(
                        "Gemini stream failed: {err}"
                    ))))
                    .await;
                return;
            }
        };
        let response = match check_stream_http(response, "Gemini").await {
            Ok(resp) => resp,
            Err(err) => {
                let _sent = tx.send(Err(err)).await;
                return;
            }
        };
        let mut lines = SseLines::new(response, "Gemini");
        loop {
            match lines.next_line().await {
                Ok(Some(line)) => {
                    let Some(rest) = line.strip_prefix("data:") else {
                        continue;
                    };
                    let trimmed = rest.trim();
                    if trimmed.is_empty() {
                        continue;
                    }
                    let Ok(chunk) = serde_json::from_str::<Value>(trimmed) else {
                        continue;
                    };
                    if tx.send(Ok(chunk)).await.is_err() {
                        break;
                    }
                }
                Ok(None) => break,
                Err(err) => {
                    let _sent = tx.send(Err(err)).await;
                    break;
                }
            }
        }
    })
}
