use serde_json::{Map, Value, json};

use crate::error::FridayError;

use super::GitHub;

impl GitHub {
    pub async fn inbox(&self, all: bool) -> Result<Value, FridayError> {
        let all_str = if all { "true" } else { "false" };
        let list = self
            .get_list("notifications", &[("all", all_str), ("per_page", "20")])
            .await?;
        let items: Vec<Value> = list
            .into_iter()
            .map(|item| {
                let subject = item.get("subject").and_then(Value::as_object);
                let repo = item
                    .pointer("/repository/full_name")
                    .and_then(Value::as_str)
                    .unwrap_or("");
                let mut row = Map::new();
                row.insert("repo".to_owned(), json!(repo));
                row.insert(
                    "title".to_owned(),
                    subject
                        .and_then(|s| s.get("title"))
                        .cloned()
                        .unwrap_or_else(|| json!("")),
                );
                row.insert(
                    "kind".to_owned(),
                    subject
                        .and_then(|s| s.get("type"))
                        .cloned()
                        .unwrap_or_else(|| json!("")),
                );
                row.insert(
                    "reason".to_owned(),
                    item.get("reason").cloned().unwrap_or_else(|| json!("")),
                );
                row.insert(
                    "when".to_owned(),
                    item.get("updated_at").cloned().unwrap_or_else(|| json!("")),
                );
                row.insert(
                    "unread".to_owned(),
                    item.get("unread").cloned().unwrap_or(Value::Bool(false)),
                );
                if let Some(url) = subject.and_then(|s| s.get("url")).and_then(Value::as_str)
                    && let Some(number) = url.rsplit('/').next()
                    && number.parse::<u64>().is_ok()
                {
                    row.insert("ref".to_owned(), json!(format!("{repo}#{number}")));
                }
                Value::Object(row)
            })
            .collect();
        if items.is_empty() {
            let label = if all { "" } else { "unread " };
            Ok(json!({
                "notifications": items,
                "note": format!("No {label}notifications."),
            }))
        } else {
            Ok(json!({ "notifications": items }))
        }
    }

    pub async fn my_work(&self) -> Result<Value, FridayError> {
        let (review, mine, assigned) = tokio::try_join!(
            self.issue_search("is:open is:pr review-requested:@me archived:false", 15),
            self.issue_search("is:open is:pr author:@me archived:false", 15),
            self.issue_search("is:open is:issue assignee:@me archived:false", 15),
        )?;
        Ok(json!({
            "review_requested": review,
            "my_pull_requests": mine,
            "assigned_issues": assigned,
        }))
    }

    pub async fn search(&self, query: &str, kind: &str) -> Result<Value, FridayError> {
        if query.is_empty() {
            return Ok(json!({ "error": "Pass a search query." }));
        }
        if kind.to_lowercase().starts_with("repo") {
            let found = self
                .get_obj("search/repositories", &[("q", query), ("per_page", "10")])
                .await?;
            let repos: Vec<Value> = found
                .get("items")
                .and_then(Value::as_array)
                .map(|items| {
                    items
                        .iter()
                        .map(|it| {
                            json!({
                                "repo": it.get("full_name").cloned().unwrap_or_else(|| json!("")),
                                "description": it.get("description").cloned().unwrap_or_else(|| json!("")),
                                "stars": it.get("stargazers_count").cloned().unwrap_or_else(|| json!(0)),
                                "language": it.get("language").cloned().unwrap_or_else(|| json!("")),
                                "updated": it.get("pushed_at").cloned().unwrap_or_else(|| json!("")),
                                "url": it.get("html_url").cloned().unwrap_or_else(|| json!("")),
                            })
                        })
                        .collect()
                })
                .unwrap_or_default();
            return Ok(json!({
                "total": found.get("total_count").cloned().unwrap_or_else(|| json!(0)),
                "repos": repos,
            }));
        }
        Ok(json!({ "results": self.issue_search(query, 10).await? }))
    }

    async fn issue_search(&self, query: &str, limit: usize) -> Result<Vec<Value>, FridayError> {
        let limit_str = limit.to_string();
        let found = self
            .get_obj(
                "search/issues",
                &[("q", query), ("per_page", &limit_str), ("sort", "updated")],
            )
            .await?;
        Ok(found
            .get("items")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .map(|item| {
                        let repo = item
                            .get("repository_url")
                            .and_then(Value::as_str)
                            .and_then(|u| u.rsplit_once("/repos/"))
                            .map_or("", |(_, r)| r);
                        let num = item
                            .get("number")
                            .and_then(Value::as_u64)
                            .map_or_else(String::new, |n| n.to_string());
                        let mut row = Map::new();
                        row.insert("ref".to_owned(), json!(format!("{repo}#{num}")));
                        row.insert(
                            "title".to_owned(),
                            item.get("title").cloned().unwrap_or_else(|| json!("")),
                        );
                        row.insert(
                            "state".to_owned(),
                            item.get("state").cloned().unwrap_or_else(|| json!("")),
                        );
                        row.insert(
                            "author".to_owned(),
                            item.pointer("/user/login")
                                .cloned()
                                .unwrap_or_else(|| json!("")),
                        );
                        row.insert(
                            "updated".to_owned(),
                            item.get("updated_at").cloned().unwrap_or_else(|| json!("")),
                        );
                        row.insert(
                            "comments".to_owned(),
                            item.get("comments").cloned().unwrap_or_else(|| json!(0)),
                        );
                        row.insert("labels".to_owned(), json!(extract_labels(item)));
                        if item.get("pull_request").is_some() {
                            row.insert("kind".to_owned(), json!("pull request"));
                            row.insert(
                                "draft".to_owned(),
                                item.get("draft").cloned().unwrap_or(Value::Bool(false)),
                            );
                        } else {
                            row.insert("kind".to_owned(), json!("issue"));
                        }
                        Value::Object(row)
                    })
                    .collect()
            })
            .unwrap_or_default())
    }
}

pub fn parse_ref(reference: &str) -> Option<(String, u64)> {
    let mut text = reference.trim().to_owned();
    for prefix in ["https://", "http://", "www.", "github.com/"] {
        if text.to_lowercase().starts_with(prefix) {
            text = text.chars().skip(prefix.len()).collect();
        }
    }
    if let Some((repo, num_str)) = text.split_once('#') {
        let number: u64 = num_str.parse().ok()?;
        let segments: Vec<&str> = repo.split('/').filter(|s| !s.is_empty()).collect();
        if segments.len() == 2 {
            return Some((
                format!("{}/{}", segments.first()?, segments.get(1)?),
                number,
            ));
        }
        return None;
    }
    let parts: Vec<&str> = text.split('/').filter(|s| !s.is_empty()).collect();
    let (Some(&owner), Some(&name), Some(&kind), Some(&num_str)) =
        (parts.first(), parts.get(1), parts.get(2), parts.get(3))
    else {
        return None;
    };
    if !matches!(kind, "issues" | "pull" | "pulls") {
        return None;
    }
    let number: u64 = num_str.parse().ok()?;
    Some((format!("{owner}/{name}"), number))
}

pub(super) fn extract_labels(item: &Value) -> Vec<String> {
    item.get("labels")
        .and_then(Value::as_array)
        .map(|labels| {
            labels
                .iter()
                .filter_map(|l| l.get("name").and_then(Value::as_str).map(str::to_owned))
                .collect()
        })
        .unwrap_or_default()
}

pub(super) fn trim_chars(text: &str, limit: usize) -> String {
    if text.chars().count() > limit {
        let prefix: String = text.chars().take(limit).collect();
        format!("{prefix}…")
    } else {
        text.to_owned()
    }
}
