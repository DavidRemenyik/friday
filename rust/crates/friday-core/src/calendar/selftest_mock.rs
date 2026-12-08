use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};
use tokio::io::AsyncWriteExt as _;
use tokio::net::TcpListener;
use tokio::task::JoinHandle;
use url::form_urlencoded;

use super::selftest_http::read_http_request;
use super::types::CalendarEndpoints;

#[derive(Debug, Clone)]
pub(super) struct RecordedCall {
    pub(super) method: String,
    pub(super) query: String,
    pub(super) body: Option<Value>,
}

#[derive(Debug, Default)]
pub(super) struct MockState {
    pub(super) events: BTreeMap<String, BTreeMap<String, Value>>,
    pub(super) token_owners: BTreeMap<String, String>,
    pub(super) clients_used: BTreeMap<String, String>,
    pub(super) revoked: Vec<String>,
    pub(super) calls: Vec<RecordedCall>,
    pub(super) next_id: usize,
    pub(super) oauth_email: String,
}

#[derive(Debug)]
pub(super) struct CalendarMockServer {
    pub(super) state: Arc<Mutex<MockState>>,
    pub(super) endpoints: CalendarEndpoints,
    task: JoinHandle<()>,
}

impl Drop for CalendarMockServer {
    fn drop(&mut self) {
        self.task.abort();
    }
}

impl CalendarMockServer {
    pub(super) async fn start(initial: MockState) -> Option<Self> {
        let listener = TcpListener::bind("127.0.0.1:0").await.ok()?;
        let addr = listener.local_addr().ok()?;
        let state = Arc::new(Mutex::new(initial));
        let st = Arc::clone(&state);
        let task = tokio::spawn(async move {
            while let Ok((mut stream, _)) = listener.accept().await {
                let st = Arc::clone(&st);
                tokio::spawn(async move {
                    if let Some((method, target, headers, body)) =
                        read_http_request(&mut stream).await
                    {
                        let (status, resp_body) =
                            handle_request(&st, &method, &target, &headers, &body);
                        let resp = format!(
                            "HTTP/1.1 {status} OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{resp_body}",
                            resp_body.len()
                        );
                        let _written = stream.write_all(resp.as_bytes()).await;
                    }
                });
            }
        });
        let base = format!("http://{addr}");
        let endpoints = CalendarEndpoints {
            api_base: format!("{base}/calendar/v3/calendars/primary"),
            token_url: format!("{base}/token"),
            revoke_url: format!("{base}/revoke"),
            auth_url: format!("{base}/o/oauth2/v2/auth"),
        };
        Some(Self {
            state,
            endpoints,
            task,
        })
    }
}

fn handle_request(
    state: &Arc<Mutex<MockState>>,
    method: &str,
    target: &str,
    headers: &BTreeMap<String, String>,
    body: &[u8],
) -> (u16, String) {
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
    if path == "/revoke" {
        let form: BTreeMap<String, String> = form_urlencoded::parse(body)
            .map(|(k, v)| (k.into_owned(), v.into_owned()))
            .collect();
        if let Some(tok) = form.get("token") {
            guard.revoked.push(tok.clone());
        }
        return (200, String::new());
    }
    if path == "/token" {
        let form: BTreeMap<String, String> = form_urlencoded::parse(body)
            .map(|(k, v)| (k.into_owned(), v.into_owned()))
            .collect();
        if form.get("grant_type").map(String::as_str) == Some("authorization_code") {
            let email = guard.oauth_email.clone();
            guard.token_owners.insert("tok:oauth".to_owned(), email);
            return (
                200,
                json!({
                    "access_token": "tok:oauth",
                    "refresh_token": "refresh:oauth",
                    "expires_in": 3600,
                })
                .to_string(),
            );
        }
        let refresh = form.get("refresh_token").cloned().unwrap_or_default();
        if let Some(cid) = form.get("client_id") {
            guard.clients_used.insert(refresh.clone(), cid.clone());
        }
        return (
            200,
            json!({ "access_token": format!("tok:{refresh}"), "expires_in": 3600 }).to_string(),
        );
    }
    let token = headers
        .get("authorization")
        .and_then(|v| v.strip_prefix("Bearer "))
        .unwrap_or("");
    let Some(account) = guard.token_owners.get(token).cloned() else {
        return (
            401,
            json!({ "error": { "message": "Invalid token" } }).to_string(),
        );
    };
    let rel = path.trim_start_matches("/calendar/v3/calendars/primary/");
    let parsed_body = (!body.is_empty())
        .then(|| serde_json::from_slice::<Value>(body).ok())
        .flatten();
    guard.calls.push(RecordedCall {
        method: method.to_owned(),
        query: query.to_owned(),
        body: parsed_body.clone(),
    });
    handle_calendar_path(&mut guard, &account, method, rel, query, parsed_body)
}

fn handle_calendar_path(
    guard: &mut MockState,
    account: &str,
    method: &str,
    rel: &str,
    query: &str,
    parsed_body: Option<Value>,
) -> (u16, String) {
    if rel == "events" {
        if method == "POST" {
            guard.next_id += 1;
            let id = format!("new{}", guard.next_id);
            let mut event = parsed_body.unwrap_or_else(|| json!({}));
            if let Some(obj) = event.as_object_mut() {
                obj.insert("id".to_owned(), json!(id));
            }
            guard
                .events
                .entry(account.to_owned())
                .or_default()
                .insert(id, event.clone());
            return (200, event.to_string());
        }
        let q_filter = form_urlencoded::parse(query.as_bytes())
            .find(|(k, _)| k == "q")
            .map(|(_, v)| v.to_lowercase());
        let list: Vec<Value> = guard
            .events
            .get(account)
            .map(|map| {
                map.values()
                    .filter(|ev| match &q_filter {
                        Some(q) => ev
                            .get("summary")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_lowercase()
                            .contains(q),
                        None => true,
                    })
                    .cloned()
                    .collect()
            })
            .unwrap_or_default();
        return (
            200,
            json!({ "summary": account, "items": list }).to_string(),
        );
    }
    let id = rel.trim_start_matches("events/");
    let Some(account_map) = guard.events.get_mut(account) else {
        return (
            404,
            json!({ "error": { "message": "Not Found" } }).to_string(),
        );
    };
    match method {
        "PATCH" => {
            let Some(event) = account_map.get_mut(id) else {
                return (
                    404,
                    json!({ "error": { "message": "Not Found" } }).to_string(),
                );
            };
            if let (Some(target_obj), Some(patch_obj)) = (
                event.as_object_mut(),
                parsed_body.as_ref().and_then(Value::as_object),
            ) {
                for (k, v) in patch_obj {
                    target_obj.insert(k.clone(), v.clone());
                }
            }
            (200, event.to_string())
        }
        "DELETE" => {
            if account_map.remove(id).is_none() {
                return (
                    404,
                    json!({ "error": { "message": "Not Found" } }).to_string(),
                );
            }
            (204, String::new())
        }
        _ => match account_map.get(id) {
            Some(event) => (200, event.to_string()),
            None => (
                404,
                json!({ "error": { "message": "Not Found" } }).to_string(),
            ),
        },
    }
}
