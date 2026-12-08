use jiff::Timestamp;
use jiff::tz::TimeZone;
use serde_json::{Value, json};

use crate::account::SecretString;
use crate::connections::turns::rfc3986_encode;
use crate::error::FridayError;

use super::GoogleCalendar;
use super::format::rfc3339_stamp;
use super::types::{REFRESH_KEY, scoped};

impl GoogleCalendar {
    pub(super) async fn access_token(&self, account: &str) -> Result<SecretString, FridayError> {
        if let Some(cached) = self.cached_access_token(account) {
            return Ok(cached);
        }
        let refresh = self
            .secrets
            .read(&scoped(REFRESH_KEY, account))
            .filter(|s| !s.expose().is_empty())
            .ok_or_else(|| FridayError::new(format!("{account} isn't connected")))?;
        let client = self
            .client_for(&Self::domain(account))
            .ok_or_else(|| FridayError::new(format!("{account} isn't connected")))?;
        let reply = self
            .post_token(&[
                ("grant_type", "refresh_token"),
                ("refresh_token", refresh.expose()),
                ("client_id", &client.id),
                ("client_secret", client.secret.expose()),
            ])
            .await?;
        let token = reply
            .get("access_token")
            .and_then(Value::as_str)
            .ok_or_else(|| {
                FridayError::new(format!(
                    "the sign-in for {account} expired; connect it again"
                ))
            })?;
        let expires_in = reply
            .get("expires_in")
            .and_then(Value::as_i64)
            .unwrap_or(3000);
        let secret = SecretString::new(token);
        self.cache_access_token(account, secret.clone(), expires_in);
        Ok(secret)
    }

    pub(super) async fn post_token(&self, form: &[(&str, &str)]) -> Result<Value, FridayError> {
        let body = form
            .iter()
            .map(|(k, v)| format!("{k}={}", rfc3986_encode(v)))
            .collect::<Vec<_>>()
            .join("&");
        let resp = self
            .http
            .post(&self.endpoints.token_url)
            .header("Content-Type", "application/x-www-form-urlencoded")
            .body(body)
            .send()
            .await
            .map_err(|err| FridayError::new(err.to_string()))?;
        let bytes = resp
            .bytes()
            .await
            .map_err(|err| FridayError::new(err.to_string()))?;
        Ok(serde_json::from_slice(&bytes).unwrap_or_else(|_| json!({})))
    }

    pub(super) async fn send_api(
        &self,
        account: &str,
        method: &str,
        path: &str,
        query: &[(&str, &str)],
        body: Option<&Value>,
    ) -> Result<Value, FridayError> {
        let token = self.access_token(account).await?;
        match self
            .raw_request(token.expose(), method, path, query, body)
            .await
        {
            Ok(val) => Ok(val),
            Err(err) if err.status == Some(401) => {
                self.clear_access_token(account);
                Err(err)
            }
            Err(err) => Err(err),
        }
    }

    pub(super) async fn raw_request(
        &self,
        token: &str,
        method: &str,
        path: &str,
        query: &[(&str, &str)],
        body: Option<&Value>,
    ) -> Result<Value, FridayError> {
        let base = self.endpoints.api_base.trim_end_matches('/');
        let mut url = format!("{base}/{path}");
        if !query.is_empty() {
            let encoded = query
                .iter()
                .map(|(k, v)| format!("{k}={}", rfc3986_encode(v)))
                .collect::<Vec<_>>()
                .join("&");
            url.push('?');
            url.push_str(&encoded);
        }
        let parsed_method = reqwest::Method::from_bytes(method.as_bytes())
            .map_err(|err| FridayError::new(err.to_string()))?;
        let mut req = self
            .http
            .request(parsed_method, &url)
            .header("Authorization", format!("Bearer {token}"));
        if let Some(payload) = body {
            req = req
                .header("Content-Type", "application/json")
                .body(payload.to_string());
        }
        let resp = req
            .send()
            .await
            .map_err(|err| FridayError::new(err.to_string()))?;
        let status = resp.status().as_u16();
        let bytes = resp
            .bytes()
            .await
            .map_err(|err| FridayError::new(err.to_string()))?;
        if !(200..300).contains(&status) {
            let msg = serde_json::from_slice::<Value>(&bytes)
                .ok()
                .and_then(|v| {
                    v.pointer("/error/message")
                        .and_then(Value::as_str)
                        .map(str::to_owned)
                })
                .unwrap_or_else(|| format!("HTTP {status}"));
            return Err(FridayError::with_status(msg, status));
        }
        if bytes.is_empty() {
            return Ok(json!({}));
        }
        Ok(serde_json::from_slice(&bytes).unwrap_or_else(|_| json!({})))
    }

    pub(super) async fn list_events(
        &self,
        account: &str,
        from: Timestamp,
        to: Timestamp,
        query: Option<&str>,
    ) -> Result<Vec<Value>, FridayError> {
        let time_min = rfc3339_stamp(from, &TimeZone::UTC);
        let time_max = rfc3339_stamp(to, &TimeZone::UTC);
        let mut items: Vec<(&str, &str)> = vec![
            ("timeMin", &time_min),
            ("timeMax", &time_max),
            ("singleEvents", "true"),
            ("orderBy", "startTime"),
            ("maxResults", "25"),
        ];
        if let Some(q) = query {
            items.push(("q", q));
        }
        let reply = self
            .send_api(account, "GET", "events", &items, None)
            .await?;
        Ok(reply
            .get("items")
            .and_then(Value::as_array)
            .map(|list| {
                list.iter()
                    .filter(|ev| ev.get("status").and_then(Value::as_str) != Some("cancelled"))
                    .cloned()
                    .collect()
            })
            .unwrap_or_default())
    }

    pub(super) async fn get_event(&self, id: &str, account: &str) -> Result<Value, FridayError> {
        self.send_api(
            account,
            "GET",
            &format!("events/{}", rfc3986_encode(id)),
            &[],
            None,
        )
        .await
    }
}
