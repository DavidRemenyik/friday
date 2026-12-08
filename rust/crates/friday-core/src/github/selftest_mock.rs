use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};
use tokio::io::AsyncWriteExt as _;
use tokio::net::TcpListener;
use tokio::task::JoinHandle;

use crate::calendar::read_http_request_for_test;

#[derive(Debug, Clone)]
pub(super) struct GitHubCall {
    pub(super) method: String,
    pub(super) auth: String,
    pub(super) body: Option<Value>,
}

#[derive(Debug)]
pub(super) struct GitHubMockServer {
    pub(super) calls: Arc<Mutex<Vec<GitHubCall>>>,
    pub(super) api_base: String,
    task: JoinHandle<()>,
}

impl Drop for GitHubMockServer {
    fn drop(&mut self) {
        self.task.abort();
    }
}

impl GitHubMockServer {
    pub(super) async fn start() -> Option<Self> {
        let listener = TcpListener::bind("127.0.0.1:0").await.ok()?;
        let addr = listener.local_addr().ok()?;
        let calls = Arc::new(Mutex::new(Vec::new()));
        let rec = Arc::clone(&calls);
        let task = tokio::spawn(async move {
            while let Ok((mut stream, _)) = listener.accept().await {
                let rec = Arc::clone(&rec);
                tokio::spawn(async move {
                    if let Some((method, target, headers, body)) =
                        read_http_request_for_test(&mut stream).await
                    {
                        let (status, resp_body) =
                            handle_github(&rec, &method, &target, &headers, &body);
                        let resp = format!(
                            "HTTP/1.1 {status} OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{resp_body}",
                            resp_body.len()
                        );
                        let _written = stream.write_all(resp.as_bytes()).await;
                    }
                });
            }
        });
        Some(Self {
            calls,
            api_base: format!("http://{addr}"),
            task,
        })
    }
}

fn handle_github(
    calls: &Arc<Mutex<Vec<GitHubCall>>>,
    method: &str,
    target: &str,
    headers: &BTreeMap<String, String>,
    body: &[u8],
) -> (u16, String) {
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    let auth = headers.get("authorization").cloned().unwrap_or_default();
    let parsed_body = (!body.is_empty())
        .then(|| serde_json::from_slice::<Value>(body).ok())
        .flatten();
    calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .push(GitHubCall {
            method: method.to_owned(),
            auth: auth.clone(),
            body: parsed_body,
        });
    if auth != "Bearer good" && auth != "Bearer cli" {
        return (401, json!({ "message": "Bad credentials" }).to_string());
    }
    route_github(method, path, query)
}

fn route_github(method: &str, path: &str, query: &str) -> (u16, String) {
    match path {
        "/user" => (200, json!({ "login": "ada" }).to_string()),
        "/notifications" => (
            200,
            json!([{
                "reason": "review_requested",
                "unread": true,
                "updated_at": "2026-12-04T09:00:00Z",
                "repository": { "full_name": "acme/app" },
                "subject": {
                    "title": "Fix login",
                    "type": "PullRequest",
                    "url": "https://api.github.com/repos/acme/app/pulls/42"
                }
            }])
            .to_string(),
        ),
        "/search/issues" => search_issues_reply(query),
        "/search/repositories" => (
            200,
            json!({
                "total_count": 1,
                "items": [{
                    "full_name": "acme/app",
                    "description": "Demo app",
                    "stargazers_count": 12,
                    "language": "Rust",
                    "pushed_at": "2026-12-04T09:00:00Z",
                    "html_url": "https://github.com/acme/app"
                }]
            })
            .to_string(),
        ),
        _ => route_repo_path(method, path),
    }
}

fn search_issues_reply(query: &str) -> (u16, String) {
    let pr = query.contains("is%3Apr") || query.contains("is:pr");
    let mut item = json!({
        "number": if pr { 42 } else { 7 },
        "title": if pr { "Fix login" } else { "Crash on start" },
        "state": "open",
        "repository_url": "https://api.github.com/repos/acme/app",
        "user": { "login": "sam" },
        "labels": [{ "name": "bug" }],
        "updated_at": "2026-12-04T09:00:00Z",
        "comments": 2
    });
    if pr && let Some(obj) = item.as_object_mut() {
        obj.insert("pull_request".to_owned(), json!({ "url": "x" }));
        obj.insert("draft".to_owned(), json!(false));
    }
    (
        200,
        json!({ "total_count": 1, "items": [item] }).to_string(),
    )
}

fn route_repo_path(method: &str, path: &str) -> (u16, String) {
    match path {
        "/repos/acme/app/issues/42" => (
            200,
            json!({
                "title": "Fix login",
                "state": "open",
                "user": { "login": "sam" },
                "labels": [{ "name": "bug" }],
                "body": "Login loops.",
                "comments": 1,
                "pull_request": { "url": "x" },
                "html_url": "https://github.com/acme/app/pull/42"
            })
            .to_string(),
        ),
        "/repos/acme/app/issues/42/comments" => {
            if method == "POST" {
                (
                    201,
                    json!({ "html_url": "https://github.com/acme/app/pull/42#c1" }).to_string(),
                )
            } else {
                (
                    200,
                    json!([{
                        "user": { "login": "ada" },
                        "created_at": "2026-12-04T10:00:00Z",
                        "body": "Looks good"
                    }])
                    .to_string(),
                )
            }
        }
        "/repos/acme/app/pulls/42" => (
            200,
            json!({
                "draft": false,
                "merged": false,
                "mergeable_state": "clean",
                "additions": 10,
                "deletions": 2,
                "changed_files": 3,
                "head": { "ref": "fix-login", "sha": "abc" },
                "base": { "ref": "main" }
            })
            .to_string(),
        ),
        "/repos/acme/app/commits/abc/check-runs" => (
            200,
            json!({
                "check_runs": [
                    { "status": "completed", "conclusion": "success" },
                    { "status": "completed", "conclusion": "failure" }
                ]
            })
            .to_string(),
        ),
        "/repos/acme/app/commits/abc/status" => (
            200,
            json!({ "statuses": [{ "state": "success" }] }).to_string(),
        ),
        _ => (404, json!({ "message": "Not Found" }).to_string()),
    }
}
