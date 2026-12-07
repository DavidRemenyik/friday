use std::sync::PoisonError;
use std::time::Duration;

use serde_json::{Value, json};
use url::Url;

use crate::services::{context_url, gateway_url};

use super::Account;
use super::cloud::{self, CloudRequest, SealedRequest};
use super::credentials::SecretString;
use super::error::AccountError;
use super::state::{AccessStatus, InvitesState, LiveRequest, SentInvite};

impl Account {
    pub async fn request(&self, req: &CloudRequest<'_>) -> Result<Vec<u8>, AccountError> {
        let gateway = gateway_url(&self.settings).ok_or(AccountError::GatewayNotConfigured)?;
        self.request_at(&gateway, req).await
    }

    pub async fn request_at(
        &self,
        base: &Url,
        req: &CloudRequest<'_>,
    ) -> Result<Vec<u8>, AccountError> {
        let url = cloud::build_service_url(base, req.path)?;
        self.sealed.ensure_allowed_host(&url, &self.settings)?;
        let token = self.id_token().await?;
        let sealed_req = SealedRequest {
            url,
            method: req.method.clone(),
            body: req.body,
            timeout: req.timeout,
            service_name: "Friday gateway",
        };
        self.sealed.send(&sealed_req, &token, &self.settings).await
    }

    pub async fn context_request(
        &self,
        req: &CloudRequest<'_>,
        uses_local_provider: bool,
    ) -> Result<Vec<u8>, AccountError> {
        if uses_local_provider {
            return Err(AccountError::CloudContextPausedForLocalModel);
        }
        let base = context_url(&self.settings).ok_or(AccountError::ContextNotConfigured)?;
        let url = cloud::build_service_url(&base, req.path)?;
        self.sealed.ensure_allowed_host(&url, &self.settings)?;
        let token = self.id_token().await?;
        let sealed_req = SealedRequest {
            url,
            method: req.method.clone(),
            body: req.body,
            timeout: req.timeout,
            service_name: "Cloud context",
        };
        self.sealed.send(&sealed_req, &token, &self.settings).await
    }

    pub async fn stream(
        &self,
        path: &str,
        body: &[u8],
        timeout: Duration,
    ) -> Result<reqwest::Response, AccountError> {
        let gateway = gateway_url(&self.settings).ok_or(AccountError::GatewayNotConfigured)?;
        let url = cloud::build_service_url(&gateway, path)?;
        self.sealed.ensure_allowed_host(&url, &self.settings)?;
        let token = self.id_token().await?;
        let sealed_req = SealedRequest {
            url,
            method: reqwest::Method::POST,
            body: Some(body),
            timeout,
            service_name: "Friday gateway",
        };
        self.sealed
            .stream(&sealed_req, &token, &self.settings)
            .await
    }

    pub async fn live_request(&self) -> Result<LiveRequest, AccountError> {
        let gateway = gateway_url(&self.settings).ok_or(AccountError::GatewayNotConfigured)?;
        self.sealed.ensure_allowed_host(&gateway, &self.settings)?;
        let url = cloud::build_live_url(&gateway)?;
        let token = self.id_token().await?;
        Ok(LiveRequest {
            url,
            authorization: SecretString::new(format!("Bearer {}", token.expose())),
        })
    }

    // Mirrors `Account.checkAccess()` in `Sources/Friday/Account.swift` L123-134.
    pub async fn check_access(&self) -> Result<AccessStatus, AccountError> {
        if !self.is_signed_in() {
            return Err(AccountError::NotSignedIn);
        }
        let req = CloudRequest::post("access", None, Duration::from_secs(20));
        let bytes = self.request(&req).await?;
        let waitlisted = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v.get("access")?.as_str().map(|s| s == "waitlist"))
            .unwrap_or(false);
        {
            let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            guard.waitlisted = waitlisted;
            self.publish(&guard);
        }
        Ok(if waitlisted {
            AccessStatus::Waitlist
        } else {
            AccessStatus::Approved
        })
    }

    pub async fn load_invites(&self) -> Result<(), AccountError> {
        let req = CloudRequest::post("invites", None, Duration::from_secs(20));
        let bytes = self.request(&req).await?;
        self.apply_invites(&bytes);
        Ok(())
    }

    pub async fn send_invite(&self, address: &str) -> Result<(), AccountError> {
        let payload = serde_json::to_vec(&json!({ "email": address }))?;
        let req = CloudRequest::post("invites/send", Some(&payload), Duration::from_secs(30));
        let bytes = self.request(&req).await?;
        self.apply_invites(&bytes);
        Ok(())
    }

    // Mirrors `Account.reportDiscovery` in `Sources/Friday/Account.swift` L95-110.
    pub async fn report_discovery(
        &self,
        channel: &str,
        detail: Option<&str>,
    ) -> Result<(), AccountError> {
        if !self.is_signed_in() {
            return Ok(());
        }
        let mut payload = serde_json::Map::new();
        payload.insert("channel".to_owned(), Value::String(channel.to_owned()));
        if let Some(trimmed) = detail.map(str::trim).filter(|s| !s.is_empty()) {
            let capped: String = trimmed.chars().take(200).collect();
            payload.insert("detail".to_owned(), Value::String(capped));
        }
        let body = serde_json::to_vec(&Value::Object(payload))?;
        let req = CloudRequest::post("account/discovery", Some(&body), Duration::from_secs(20));
        let _bytes = self.request(&req).await?;
        Ok(())
    }

    fn apply_invites(&self, bytes: &[u8]) {
        let Ok(Value::Object(reply)) = serde_json::from_slice::<Value>(bytes) else {
            return;
        };
        let left = reply.get("left").and_then(Value::as_u64);
        let sent = reply
            .get("sent")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .filter_map(|item| {
                        let email = item.get("email")?.as_str()?.to_owned();
                        let joined = item.get("joined").and_then(Value::as_bool).unwrap_or(false);
                        Some(SentInvite { email, joined })
                    })
                    .collect()
            })
            .unwrap_or_default();
        let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard.invites = Some(InvitesState { left, sent });
        self.publish(&guard);
    }
}
