use std::time::Duration;

use serde_json::{Value, json};

use super::desk::{ENDED_STATUSES, FridayAgents};
use super::runner::Subagents;
use super::types::DropProject;

impl Subagents {
    pub async fn projects(&self) -> Result<Vec<DropProject>, String> {
        let Some(desk) = self.configured_desk() else {
            return Err("Friday Agents Chat is not installed.".to_owned());
        };
        desk.projects().await
    }

    pub async fn list_projects_tool(&self) -> Value {
        match self.projects().await {
            Err(err) => json!({
                "error": format!(
                    "The project list could not be read: {err} Tell the user the lookup failed; list_files on ~/projects still shows their folders."
                )
            }),
            Ok(list) if list.is_empty() => json!({
                "projects": [],
                "message": "Friday Agents Chat has no projects yet."
            }),
            Ok(list) => json!({
                "projects": list.into_iter().map(|p| json!({
                    "name": p.title,
                    "folder": p.path
                })).collect::<Vec<_>>()
            }),
        }
    }

    pub async fn agent_threads(&self, kind: &str) -> Value {
        let Some(desk) = self.configured_desk() else {
            return json!({
                "error": "Friday Agents Chat's threads could not be read: Friday Agents Chat is not installed. If it is not running, open it with open_app."
            });
        };
        let projects = match self.projects().await {
            Ok(list) => list,
            Err(err) => {
                return json!({
                    "error": format!(
                        "Friday Agents Chat's threads could not be read: {err} If it is not running, open it with open_app."
                    )
                });
            }
        };
        let mut all_rows = Vec::new();
        for project in projects {
            let args = vec![
                "list".to_owned(),
                "--project".to_owned(),
                project.path.clone(),
                "--json".to_owned(),
            ];
            let res = desk.thread(&args, Duration::from_secs(30)).await;
            if let Ok(Value::Array(rows)) = serde_json::from_str::<Value>(&res.stdout) {
                for mut row in rows {
                    if let Value::Object(ref mut map) = row {
                        map.insert("project".to_owned(), Value::String(project.title.clone()));
                    }
                    all_rows.push(row);
                }
            }
        }
        let mut threads = Vec::new();
        for row in all_rows {
            if let Some((id, link, item)) = format_thread_row(&row, kind) {
                if let Some(link) = link {
                    self.lock().thread_links.insert(id, link);
                }
                threads.push(item);
            }
        }
        threads.sort_by(|a, b| {
            let ua = a.get("updated").and_then(Value::as_str).unwrap_or("");
            let ub = b.get("updated").and_then(Value::as_str).unwrap_or("");
            ub.cmp(ua)
        });
        if threads.is_empty() {
            json!({ "threads": [], "message": "No threads in Friday Agents Chat yet." })
        } else {
            threads.truncate(25);
            json!({ "threads": threads })
        }
    }

    pub fn open_agent_thread(&self, id: &str) -> Value {
        let link = self.lock().thread_links.get(id).cloned();
        let Some(link) = link else {
            return json!({ "error": "Unknown thread id; call list_agent_threads first." });
        };
        match FridayAgents::open_thread_link(&link) {
            Ok(()) => json!({ "ok": true }),
            Err(err) => json!({ "error": err }),
        }
    }

    pub fn running_thread_count_from_rows(rows: &[Value]) -> usize {
        rows.iter()
            .filter(|row| {
                let status = row.get("status").and_then(Value::as_str).unwrap_or("");
                !status.is_empty() && status != "idle" && !ENDED_STATUSES.contains(&status)
            })
            .count()
    }
}

fn format_thread_row(row: &Value, kind: &str) -> Option<(String, Option<String>, Value)> {
    let id = row.get("threadId").and_then(Value::as_str)?;
    let provider = row
        .get("providerInstanceId")
        .and_then(Value::as_str)
        .unwrap_or("");
    let agent = if provider == "omo" {
        "complex"
    } else {
        provider
    };
    if !kind.is_empty() && agent != kind {
        return None;
    }
    let link = row.get("link").and_then(Value::as_str).map(str::to_owned);
    let waiting_on: Vec<String> = row
        .get("pendingBackgroundTasks")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|t| {
                    t.get("description")
                        .or_else(|| t.get("kind"))
                        .and_then(Value::as_str)
                        .map(str::to_owned)
                })
                .collect()
        })
        .unwrap_or_default();
    let mut item = json!({
        "id": id,
        "agent": agent,
        "title": row.get("title").and_then(Value::as_str).unwrap_or(""),
        "project": row.get("project").and_then(Value::as_str).unwrap_or(""),
        "status": if waiting_on.is_empty() {
            row.get("status").and_then(Value::as_str).unwrap_or("")
        } else {
            "working"
        },
        "updated": row.get("updatedAt").and_then(Value::as_str).unwrap_or(""),
    });
    if !waiting_on.is_empty()
        && let Value::Object(ref mut map) = item
    {
        map.insert("waiting_on".to_owned(), json!(waiting_on));
    }
    Some((id.to_owned(), link, item))
}
