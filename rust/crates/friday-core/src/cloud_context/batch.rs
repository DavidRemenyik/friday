use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use serde_json::{Map, Value, json};

use crate::account::CloudRequest;
use crate::services::context_url;

use super::crypto::CloudContextError;
use super::{CloudContext, REQUEST_TIMEOUT, SyncChange};

const MAX_BATCH_ITEMS: usize = 500;
const MAX_BATCH_BYTES: usize = 3_900_000;

impl CloudContext {
    pub(super) async fn release_key(&self, key: &[u8; 32]) -> Result<String, CloudContextError> {
        let base = context_url(&self.settings).ok_or(CloudContextError::NotConfigured)?;
        let attested = self.account.sealed().cloud().attest(&base).await?;
        let wrapped = self.account.sealed().cloud().wrap(key, &attested)?;
        let body = serde_json::to_vec(&json!({ "wrapped": STANDARD.encode(&wrapped) }))?;
        let req = CloudRequest {
            path: "context/key",
            method: reqwest::Method::PUT,
            body: Some(&body),
            timeout: REQUEST_TIMEOUT,
        };
        let _resp = self.account.context_request(&req, false).await?;
        Ok(attested.digest().to_owned())
    }

    pub(super) async fn send_batches(
        &mut self,
        changes: Vec<SyncChange>,
    ) -> Result<(), CloudContextError> {
        let mut batch = Vec::new();
        let mut size = 0usize;
        for change in changes {
            let cost = change.id.len() + change.sealed.as_ref().map_or(0, String::len) + 48;
            if !batch.is_empty()
                && (batch.len() == MAX_BATCH_ITEMS || size.saturating_add(cost) > MAX_BATCH_BYTES)
            {
                self.send_one_batch(&batch).await?;
                batch.clear();
                size = 0;
            }
            size = size.saturating_add(cost);
            batch.push(change);
        }
        if !batch.is_empty() {
            self.send_one_batch(&batch).await?;
        }
        Ok(())
    }

    async fn send_one_batch(&mut self, batch: &[SyncChange]) -> Result<(), CloudContextError> {
        let upserts: Vec<Value> = batch
            .iter()
            .filter_map(|c| {
                let sealed = c.sealed.as_ref()?;
                let mut map = Map::new();
                map.insert("id".to_owned(), json!(c.id));
                map.insert("data".to_owned(), json!(sealed));
                if let Some(ttl) = c.delete_after {
                    map.insert("deleteAfter".to_owned(), json!(ttl));
                }
                Some(Value::Object(map))
            })
            .collect();
        let deletes: Vec<&str> = batch
            .iter()
            .filter(|c| c.sealed.is_none())
            .map(|c| c.id.as_str())
            .collect();
        let body = serde_json::to_vec(&json!({ "upserts": upserts, "deletes": deletes }))?;
        let _resp = self
            .account
            .context_request(
                &CloudRequest::post("context/sync", Some(&body), REQUEST_TIMEOUT),
                false,
            )
            .await?;
        if let Some(state) = &mut self.state {
            for change in batch {
                if let Some(hash) = &change.hash {
                    state.hashes.insert(change.id.clone(), hash.clone());
                } else {
                    state.hashes.remove(&change.id);
                }
            }
        }
        self.save_state()
    }
}
