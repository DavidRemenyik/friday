use serde_json::{Value, json};

use super::desk::{ENDED_STATUSES, FridayAgents};
use super::types::{AgentTurn, CheckProgress, DropProject};

pub(super) async fn resolve_choice(
    is_runner: bool,
    agent: &str,
    desk: Option<&FridayAgents>,
) -> Result<Vec<String>, String> {
    if is_runner {
        return Ok(if agent.is_empty() {
            Vec::new()
        } else {
            vec!["--provider".to_owned(), agent.to_owned()]
        });
    }
    let Some(desk) = desk else {
        return Err("Friday Agents Chat is not installed.".to_owned());
    };
    if !desk.ready().await {
        return Err(
            "Friday Agents Chat did not start. Its folder is set in the dashboard under Connections."
                .to_owned(),
        );
    }
    if agent.is_empty() {
        return Ok(["--provider", "omo", "--model", "default"]
            .map(str::to_owned)
            .to_vec());
    }
    let known = desk.agents().await;
    let Some(model) = known.get(agent) else {
        let available = known.keys().cloned().collect::<Vec<_>>().join(", ");
        return Err(format!(
            "No agent named {agent} in Friday Agents Chat. Available: {available}."
        ));
    };
    if model.is_empty() {
        return Err(format!(
            "{agent} has no default model in Friday Agents Chat. Leave the agent out to use Friday Agents Chat's own default."
        ));
    }
    Ok(vec![
        "--provider".to_owned(),
        agent.to_owned(),
        "--model".to_owned(),
        model.clone(),
    ])
}

pub(super) fn parse_agents_map(rows: &[Value]) -> std::collections::BTreeMap<String, String> {
    let mut map = std::collections::BTreeMap::new();
    for row in rows {
        if let Some(id) = row.get("providerInstanceId").and_then(Value::as_str) {
            let model = row
                .get("defaultModel")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned();
            map.insert(id.to_owned(), model);
        }
    }
    map
}

pub(super) fn first_non_empty_snippet(stderr: &str, stdout: &str, limit: usize) -> String {
    let raw = if stderr.trim().is_empty() {
        stdout.trim()
    } else {
        stderr.trim()
    };
    raw.chars().take(limit).collect()
}

pub(super) fn parse_drop_project(row: &Value) -> Option<DropProject> {
    let title = row.get("title").and_then(Value::as_str)?.to_owned();
    let path = row.get("workspaceRoot").and_then(Value::as_str)?.to_owned();
    let icon = row.get("projectIcon");
    let emoji = icon
        .filter(|i| i.get("kind").and_then(Value::as_str) == Some("emoji"))
        .and_then(|i| i.get("emoji"))
        .and_then(Value::as_str)
        .map(str::to_owned);
    let monogram = row.get("monogram");
    Some(DropProject {
        title,
        path,
        icon_path: row
            .get("faviconPath")
            .and_then(Value::as_str)
            .map(str::to_owned),
        emoji,
        letters: monogram
            .and_then(|m| m.get("text"))
            .and_then(Value::as_str)
            .map(str::to_owned),
        color: monogram
            .and_then(|m| m.get("color"))
            .and_then(Value::as_str)
            .map(str::to_owned),
    })
}

pub(super) fn parse_check_progress(json: &Value) -> CheckProgress {
    let Some(thread) = json.get("thread") else {
        return CheckProgress::default();
    };
    let status = thread.get("status").and_then(Value::as_str).unwrap_or("");
    let run = thread
        .get("latestRunId")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned();
    let messages = json
        .get("messages")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default();
    let replies: Vec<&Value> = messages
        .iter()
        .filter(|m| m.get("role").and_then(Value::as_str) == Some("assistant"))
        .collect();
    let waiting_on: Vec<&str> = thread
        .get("pendingBackgroundTasks")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|t| {
                    t.get("description")
                        .or_else(|| t.get("kind"))
                        .and_then(Value::as_str)
                })
                .collect()
        })
        .unwrap_or_default();
    let output = if waiting_on.is_empty() {
        replies
            .last()
            .and_then(|m| m.get("text"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned()
    } else {
        format!("Waiting on {}", waiting_on.join(", "))
    };
    let mut progress = CheckProgress {
        turn: None,
        run: run.clone(),
        output,
        closed: false,
    };
    let request = json
        .get("pendingRequests")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first());
    let ended = ENDED_STATUSES.contains(&status) && waiting_on.is_empty();
    if request.is_none() && !ended {
        return progress;
    }
    let reply = if status == "completed" {
        replies
            .iter()
            .rev()
            .find(|m| m.get("runId").and_then(Value::as_str) == Some(run.as_str()))
            .and_then(|m| m.get("text"))
            .and_then(Value::as_str)
            .unwrap_or("")
    } else {
        ""
    };
    let err_str = json.get("error").and_then(Value::as_str).unwrap_or("");
    let turn_status = if request.is_some() { "waiting" } else { status };
    let mut turn = AgentTurn::simple(turn_status, reply, err_str);
    if let Some(req) = request {
        turn.read_request(req);
    }
    progress.turn = Some(turn);
    progress
}

pub(super) fn parse_messages(json: &Value) -> Option<Vec<Value>> {
    let messages = json.get("messages")?.as_array()?;
    Some(
        messages
            .iter()
            .filter_map(|msg| {
                let role = msg.get("role").and_then(Value::as_str)?;
                let text = msg.get("text").and_then(Value::as_str)?.trim();
                if text.is_empty() {
                    return None;
                }
                let clipped: String = text.chars().take(1200).collect();
                Some(json!({ "role": role, "text": clipped }))
            })
            .collect(),
    )
}
