use std::sync::PoisonError;

use serde_json::{Map, Value, json};

use crate::error::FridayError;

use super::read::{extract_labels, parse_ref, trim_chars};
use super::{GitHub, PendingComment};

impl GitHub {
    pub async fn read(&self, reference: &str) -> Result<Value, FridayError> {
        let Some((repo, number)) = parse_ref(reference) else {
            return Ok(json!({
                "error": "Use owner/repo#number or a github.com issue or pull request URL."
            }));
        };
        let issue = self
            .get_obj(&format!("repos/{repo}/issues/{number}"), &[])
            .await?;
        let comments = self
            .get_list(
                &format!("repos/{repo}/issues/{number}/comments"),
                &[("per_page", "100")],
            )
            .await?;
        let skip = comments.len().saturating_sub(8);
        let latest_comments: Vec<Value> = comments
            .into_iter()
            .skip(skip)
            .map(|c| {
                let body = c.get("body").and_then(Value::as_str).unwrap_or("");
                json!({
                    "author": c.pointer("/user/login").cloned().unwrap_or_else(|| json!("")),
                    "when": c.get("created_at").cloned().unwrap_or_else(|| json!("")),
                    "text": trim_chars(body, 1200),
                })
            })
            .collect();
        let body = issue.get("body").and_then(Value::as_str).unwrap_or("");
        let mut map = Map::new();
        map.insert("ref".to_owned(), json!(format!("{repo}#{number}")));
        map.insert(
            "title".to_owned(),
            issue.get("title").cloned().unwrap_or_else(|| json!("")),
        );
        map.insert(
            "state".to_owned(),
            issue.get("state").cloned().unwrap_or_else(|| json!("")),
        );
        map.insert(
            "author".to_owned(),
            issue
                .pointer("/user/login")
                .cloned()
                .unwrap_or_else(|| json!("")),
        );
        map.insert("labels".to_owned(), json!(extract_labels(&issue)));
        map.insert(
            "created".to_owned(),
            issue
                .get("created_at")
                .cloned()
                .unwrap_or_else(|| json!("")),
        );
        map.insert(
            "updated".to_owned(),
            issue
                .get("updated_at")
                .cloned()
                .unwrap_or_else(|| json!("")),
        );
        map.insert("body".to_owned(), json!(trim_chars(body, 4000)));
        map.insert(
            "comment_count".to_owned(),
            issue.get("comments").cloned().unwrap_or_else(|| json!(0)),
        );
        map.insert(
            "url".to_owned(),
            issue.get("html_url").cloned().unwrap_or_else(|| json!("")),
        );
        map.insert("latest_comments".to_owned(), Value::Array(latest_comments));

        if issue.get("pull_request").is_some() {
            self.attach_pull_details(&repo, number, &mut map).await?;
        } else {
            map.insert("kind".to_owned(), json!("issue"));
        }
        Ok(Value::Object(map))
    }

    async fn attach_pull_details(
        &self,
        repo: &str,
        number: u64,
        map: &mut Map<String, Value>,
    ) -> Result<(), FridayError> {
        let pull = self
            .get_obj(&format!("repos/{repo}/pulls/{number}"), &[])
            .await?;
        let add = pull.get("additions").and_then(Value::as_u64).unwrap_or(0);
        let del = pull.get("deletions").and_then(Value::as_u64).unwrap_or(0);
        let files = pull
            .get("changed_files")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let head = pull
            .pointer("/head/ref")
            .and_then(Value::as_str)
            .unwrap_or("");
        let base = pull
            .pointer("/base/ref")
            .and_then(Value::as_str)
            .unwrap_or("");
        map.insert("kind".to_owned(), json!("pull request"));
        map.insert(
            "draft".to_owned(),
            pull.get("draft").cloned().unwrap_or(Value::Bool(false)),
        );
        map.insert(
            "merged".to_owned(),
            pull.get("merged").cloned().unwrap_or(Value::Bool(false)),
        );
        map.insert(
            "mergeable_state".to_owned(),
            pull.get("mergeable_state")
                .cloned()
                .unwrap_or_else(|| json!("unknown")),
        );
        map.insert(
            "size".to_owned(),
            json!(format!("+{add} −{del} in {files} files")),
        );
        map.insert("branches".to_owned(), json!(format!("{head} → {base}")));
        if let Some(sha) = pull.pointer("/head/sha").and_then(Value::as_str) {
            let ci = self
                .checks(repo, sha)
                .await
                .unwrap_or_else(|_| "unknown".to_owned());
            map.insert("ci".to_owned(), json!(ci));
        }
        Ok(())
    }

    pub async fn comment(&self, reference: &str, text: &str) -> Result<Value, FridayError> {
        let Some((repo, number)) = parse_ref(reference) else {
            return Ok(json!({
                "error": "Use owner/repo#number or a github.com issue or pull request URL."
            }));
        };
        if text.is_empty() {
            return Ok(json!({ "error": "Pass the comment text." }));
        }
        let fingerprint = format!("comment {repo}#{number} {text}");
        let confirmed = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            if let Some(ref pending) = guard.pending
                && pending.fingerprint == fingerprint
                && self.turns.last() > pending.at
            {
                guard.pending = None;
                true
            } else {
                guard.pending = Some(PendingComment {
                    fingerprint,
                    at: self.clock.now(),
                });
                false
            }
        };
        if !confirmed {
            return Ok(json!({
                "status_note": "Not done yet.",
                "ask": format!("Post this on {repo}#{number}: \"{}\"?", trim_chars(text, 300)),
                "next": "Say the question, wait for the user's answer, and only if they say yes call again with exactly the same arguments.",
            }));
        }
        let made = self
            .send(
                "POST",
                &format!("repos/{repo}/issues/{number}/comments"),
                &json!({ "body": text }),
            )
            .await?;
        Ok(json!({
            "done": format!("Commented on {repo}#{number}."),
            "url": made.get("html_url").cloned().unwrap_or_else(|| json!("")),
            "next": "Tell the user in one short line it's posted.",
        }))
    }

    async fn checks(&self, repo: &str, sha: &str) -> Result<String, FridayError> {
        let runs_obj = self
            .get_obj(
                &format!("repos/{repo}/commits/{sha}/check-runs"),
                &[("per_page", "100")],
            )
            .await?;
        let combined = self
            .get_obj(&format!("repos/{repo}/commits/{sha}/status"), &[])
            .await?;
        let runs = runs_obj
            .get("check_runs")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        let statuses: Vec<String> = combined
            .get("statuses")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .filter_map(|s| s.get("state").and_then(Value::as_str).map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default();
        let mut all: Vec<String> = runs
            .iter()
            .map(|r| {
                if r.get("status").and_then(Value::as_str) == Some("completed") {
                    r.get("conclusion")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_owned()
                } else {
                    "pending".to_owned()
                }
            })
            .collect();
        all.extend(statuses);
        if all.is_empty() {
            return Ok("none".to_owned());
        }
        if all.iter().any(|s| {
            matches!(
                s.as_str(),
                "failure"
                    | "timed_out"
                    | "cancelled"
                    | "action_required"
                    | "startup_failure"
                    | "error"
            )
        }) {
            return Ok("failing".to_owned());
        }
        if all
            .iter()
            .any(|s| matches!(s.as_str(), "pending" | "queued" | "in_progress"))
        {
            return Ok("pending".to_owned());
        }
        Ok("passing".to_owned())
    }
}
