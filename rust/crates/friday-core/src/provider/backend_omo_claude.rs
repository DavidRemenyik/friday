use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use friday_setup::prompts;
use serde_json::{Value, json};
use tokio::io::AsyncWriteExt as _;
use tokio::process::Command;

use super::error::ProviderError;
use super::http::EventStream;
use super::omo_auth;

const STRIPPED_ENV_VARS: [&str; 10] = [
    "CLAUDECODE",
    "CLAUDE_CODE_OAUTH_TOKEN",
    "CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR",
    "CLAUDE_CODE_SIMPLE",
    "ANTHROPIC_API_KEY",
    "ANTHROPIC_AUTH_TOKEN",
    "ANTHROPIC_BASE_URL",
    "CLAUDE_CODE_USE_BEDROCK",
    "CLAUDE_CODE_USE_VERTEX",
    "CLAUDE_CODE_USE_FOUNDRY",
];

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ClaudeCommand {
    pub arguments: Vec<String>,
    pub input: String,
}

pub fn command(model: &str, body: &Value) -> ClaudeCommand {
    let mut instruction = body
        .get("systemInstruction")
        .and_then(|s| s.get("parts"))
        .and_then(Value::as_array)
        .map(|parts| {
            parts
                .iter()
                .filter_map(|p| p.get("text").and_then(Value::as_str))
                .collect::<Vec<_>>()
                .join("\n")
        })
        .unwrap_or_default();
    if instruction.is_empty() {
        prompts::SUBSCRIPTION_INSTRUCTIONS.clone_into(&mut instruction);
    }
    if body
        .get("generationConfig")
        .and_then(|g| g.get("responseMimeType"))
        .and_then(Value::as_str)
        == Some("application/json")
    {
        instruction.push_str("\n\n");
        instruction.push_str(prompts::STRUCTURED_TEXT);
    }
    let turns: Vec<String> = body
        .get("contents")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|turn| {
            let text = visible_text(turn);
            if text.is_empty() {
                return None;
            }
            let speaker = if turn.get("role").and_then(Value::as_str) == Some("model") {
                "Assistant"
            } else {
                "User"
            };
            Some(format!("{speaker}: {text}"))
        })
        .collect();
    let arguments = vec![
        "-p".to_owned(),
        "--output-format".to_owned(),
        "json".to_owned(),
        "--model".to_owned(),
        model.to_owned(),
        "--system-prompt".to_owned(),
        instruction,
        "--no-session-persistence".to_owned(),
        "--tools".to_owned(),
        String::new(),
        "--strict-mcp-config".to_owned(),
        "--setting-sources".to_owned(),
        String::new(),
    ];
    ClaudeCommand {
        arguments,
        input: turns.join("\n"),
    }
}

pub fn parse_reply(stdout: &str) -> Result<Value, ProviderError> {
    let json: Value = serde_json::from_str(stdout)
        .map_err(|_| ProviderError::new("Claude Code returned an unreadable reply."))?;
    if json.get("type").and_then(Value::as_str) != Some("result") {
        return Err(ProviderError::new(
            "Claude Code returned an unreadable reply.",
        ));
    }
    if json.get("is_error").and_then(Value::as_bool) == Some(true) {
        return Err(ProviderError::new(
            "Claude Code reported a model error. Check your sign-in and model in omo.",
        ));
    }
    let text = json
        .get("result")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ProviderError::new("Claude Code returned an empty reply."))?;
    Ok(json!({
        "candidates": [{ "content": { "role": "model", "parts": [{ "text": text }] } }]
    }))
}

pub async fn generate(
    user_home: &Path,
    cwd: &Path,
    model: &str,
    body: &Value,
    timeout: Duration,
) -> Result<Value, ProviderError> {
    let config = omo_auth::claude_config(user_home)
        .ok_or_else(|| ProviderError::new("Sign in to Claude in omo first."))?;
    let executable = find_claude_executable(user_home)
        .ok_or_else(|| ProviderError::new("Install the Claude Code CLI to use Claude from omo."))?;
    let call = command(model, body);
    if call.input.is_empty() {
        return Err(ProviderError::new("Claude from omo needs a text prompt."));
    }

    let mut env: BTreeMap<String, String> = std::env::vars().collect();
    for key in STRIPPED_ENV_VARS {
        env.remove(key);
    }
    env.insert(
        "CLAUDE_CONFIG_DIR".to_owned(),
        config.to_string_lossy().into_owned(),
    );
    env.insert(
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC".to_owned(),
        "1".to_owned(),
    );

    let mut child = Command::new(executable)
        .args(&call.arguments)
        .current_dir(cwd)
        .env_clear()
        .envs(env)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|_| {
            ProviderError::new("Claude Code could not answer. Check your sign-in and model in omo.")
        })?;

    if let Some(mut stdin) = child.stdin.take() {
        let _wrote = stdin.write_all(call.input.as_bytes()).await;
    }

    let output = tokio::time::timeout(timeout, child.wait_with_output())
        .await
        .map_err(|_| ProviderError::with_status("Claude Code timed out.", 124))?
        .map_err(|_| {
            ProviderError::new("Claude Code could not answer. Check your sign-in and model in omo.")
        })?;

    let code = output.status.code().unwrap_or(1);
    if code == 124 {
        return Err(ProviderError::with_status("Claude Code timed out.", 124));
    }
    if !output.status.success() {
        let status = u16::try_from(code).unwrap_or(1);
        return Err(ProviderError::with_status(
            "Claude Code could not answer. Check your sign-in and model in omo.",
            status,
        ));
    }
    let stdout = String::from_utf8_lossy(&output.stdout);
    parse_reply(&stdout)
}

pub fn stream(
    user_home: PathBuf,
    cwd: PathBuf,
    model: String,
    body: Value,
    timeout: Duration,
) -> EventStream {
    EventStream::spawn(move |tx| async move {
        let result = generate(&user_home, &cwd, &model, &body, timeout).await;
        let _sent = tx.send(result).await;
    })
}

fn find_claude_executable(user_home: &Path) -> Option<PathBuf> {
    let bin_name = if cfg!(windows) {
        "claude.exe"
    } else {
        "claude"
    };
    let local = user_home.join(".local").join("bin").join(bin_name);
    if is_executable(&local) {
        return Some(local);
    }
    let path_var = std::env::var_os("PATH")?;
    for dir in std::env::split_paths(&path_var) {
        if !dir.is_absolute() {
            continue;
        }
        let candidate = dir.join(bin_name);
        if is_executable(&candidate) {
            return Some(candidate);
        }
    }
    None
}

fn is_executable(path: &Path) -> bool {
    let Ok(meta) = std::fs::metadata(path) else {
        return false;
    };
    if !meta.is_file() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        meta.permissions().mode() & 0o111 != 0
    }
    #[cfg(not(unix))]
    {
        true
    }
}

fn visible_text(content: &Value) -> String {
    content
        .get("parts")
        .and_then(Value::as_array)
        .map(|parts| {
            parts
                .iter()
                .filter(|p| p.get("thought").and_then(Value::as_bool) != Some(true))
                .filter_map(|p| p.get("text").and_then(Value::as_str))
                .collect::<String>()
        })
        .unwrap_or_default()
}
