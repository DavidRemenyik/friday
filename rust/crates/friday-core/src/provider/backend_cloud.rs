use std::sync::Arc;
use std::time::Duration;

use serde_json::{Value, json};

use crate::account::{Account, CloudRequest};

use super::error::ProviderError;
use super::http::{EventStream, SseLines};

pub async fn generate(
    account: &Account,
    model: &str,
    body: &Value,
    timeout: Duration,
) -> Result<Value, ProviderError> {
    let payload = serde_json::to_vec(&json!({ "model": model, "body": body }))
        .map_err(|err| ProviderError::new(format!("Could not encode cloud request: {err}")))?;
    let req = CloudRequest::post("generate", Some(&payload), timeout);
    let data = account.request(&req).await?;
    serde_json::from_slice::<Value>(&data)
        .map_err(|_| ProviderError::new("Friday gateway returned an unreadable reply"))
}

pub fn stream(account: Arc<Account>, model: String, body: Value, timeout: Duration) -> EventStream {
    EventStream::spawn(move |tx| async move {
        let payload = match serde_json::to_vec(&json!({
            "model": model,
            "body": body,
            "stream": true,
        })) {
            Ok(bytes) => bytes,
            Err(err) => {
                let _sent = tx
                    .send(Err(ProviderError::new(format!(
                        "Could not encode cloud request: {err}"
                    ))))
                    .await;
                return;
            }
        };
        let response = match account.stream("generate", &payload, timeout).await {
            Ok(resp) => resp,
            Err(err) => {
                let _sent = tx.send(Err(ProviderError::from(err))).await;
                return;
            }
        };
        let mut lines = SseLines::new(response, "Friday gateway");
        loop {
            match lines.next_line().await {
                Ok(Some(line)) => {
                    let Some(rest) = line.strip_prefix("data:") else {
                        continue;
                    };
                    let Ok(chunk) = serde_json::from_str::<Value>(rest.trim()) else {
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
