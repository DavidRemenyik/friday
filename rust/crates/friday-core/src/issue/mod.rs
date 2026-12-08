use std::fs;
use std::future::Future;
use std::path::PathBuf;
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;

use regex::Regex;
use serde_json::{Value, json};
use url::Url;

use crate::home::FridayHome;
use crate::log::Log;

pub mod selftest;
pub use selftest::selftest;

pub const TOOL_NAME: &str = "report_issue";
const DEFAULT_REPO: &str = "kristianvast/friday";
const DEFAULT_REPO_URL: &str = "https://github.com/kristianvast/friday";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProcessOutput {
    pub status: i32,
    pub stdout: String,
    pub stderr: String,
}

impl ProcessOutput {
    pub const fn succeeded(&self) -> bool {
        self.status == 0
    }
}

pub type ConsentFn = Arc<dyn Fn(&str, &str, &str) -> bool + Send + Sync>;
pub type RunGhFn =
    Arc<dyn Fn(Vec<String>) -> Pin<Box<dyn Future<Output = ProcessOutput> + Send>> + Send + Sync>;

pub struct IssueReporter {
    pub repo: String,
    pub log_file: PathBuf,
    pub consent: ConsentFn,
    pub run_gh: RunGhFn,
}

impl std::fmt::Debug for IssueReporter {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("IssueReporter")
            .field("repo", &self.repo)
            .field("log_file", &self.log_file)
            .finish_non_exhaustive()
    }
}

impl IssueReporter {
    pub fn for_home(home: &FridayHome) -> Self {
        Self {
            repo: parse_repo(DEFAULT_REPO_URL),
            log_file: home.join("friday.log"),
            consent: Arc::new(|_, _, _| false),
            run_gh: Arc::new(|args| Box::pin(default_run_gh(args))),
        }
    }

    pub async fn report(&self, title: &str, description: &str, labels: &str) -> Value {
        let title = title.trim();
        let description = description.trim();
        if title.is_empty() {
            return json!({ "error": "Provide a short title for the issue." });
        }
        if description.is_empty() {
            return json!({ "error": "Describe what went wrong before opening an issue." });
        }
        if !(self.consent)(&self.repo, title, description) {
            return json!({
                "created": false,
                "message": "Cancelled: did not open a GitHub issue."
            });
        }
        let body = self.build_body(description);
        let parsed_labels: Vec<String> = labels
            .split(',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned)
            .collect();
        let base_args = vec![
            "issue".to_owned(),
            "create".to_owned(),
            "--repo".to_owned(),
            self.repo.clone(),
            "--title".to_owned(),
            title.to_owned(),
            "--body".to_owned(),
            body,
        ];
        let mut args = base_args.clone();
        for label in &parsed_labels {
            args.push("--label".to_owned());
            args.push(label.clone());
        }
        let mut result = (self.run_gh)(args).await;
        if !result.succeeded() && !parsed_labels.is_empty() {
            let combined = format!("{}{}", result.stderr, result.stdout).to_lowercase();
            if combined.contains("not found") {
                result = (self.run_gh)(base_args).await;
            }
        }
        if !result.succeeded() {
            return map_gh_error(&result);
        }
        let url = result
            .stdout
            .lines()
            .map(str::trim)
            .rfind(|line| !line.is_empty())
            .unwrap_or("")
            .to_owned();
        Log::write(&format!("issue: opened {url}"));
        let message = if url.is_empty() {
            format!("Opened the GitHub issue on {}.", self.repo)
        } else {
            format!("Opened GitHub issue: {url}")
        };
        json!({
            "created": true,
            "repo": self.repo,
            "title": title,
            "url": url,
            "message": message
        })
    }

    pub fn build_body(&self, description: &str) -> String {
        let version = env!("CARGO_PKG_VERSION");
        let os = format!("{} ({})", std::env::consts::OS, std::env::consts::ARCH);
        let mut sections = vec![
            description.to_owned(),
            format!("### Environment\n- **Friday:** {version}\n- **OS:** {os}"),
        ];
        let tail = self.read_log_tail();
        if !tail.is_empty() {
            sections.push(format!(
                "<details>\n<summary>Recent friday.log</summary>\n\n```\n{tail}\n```\n</details>"
            ));
        }
        sections.join("\n\n")
    }

    fn read_log_tail(&self) -> String {
        let Ok(bytes) = fs::read(&self.log_file) else {
            return String::new();
        };
        if bytes.is_empty() {
            return String::new();
        }
        let start = bytes.len().saturating_sub(32_768);
        let text = String::from_utf8_lossy(bytes.get(start..).unwrap_or_default());
        let lines: Vec<&str> = text.lines().collect();
        let keep_from = lines.len().saturating_sub(40);
        let joined = lines.get(keep_from..).unwrap_or_default().join("\n");
        let chars: Vec<char> = joined.chars().collect();
        let clipped: String = if chars.len() > 4000 {
            chars
                .get(chars.len() - 4000..)
                .unwrap_or_default()
                .iter()
                .collect()
        } else {
            joined
        };
        redact_bearer(&clipped)
    }
}

fn map_gh_error(result: &ProcessOutput) -> Value {
    let raw = if result.stderr.is_empty() {
        result.stdout.trim()
    } else {
        result.stderr.trim()
    };
    Log::write(&format!("issue: gh failed ({}): {raw}", result.status));
    let lower = raw.to_lowercase();
    if result.status == 127 || lower.contains("no such file") {
        return json!({
            "error": "GitHub CLI (gh) is not installed. Install gh and run gh auth login."
        });
    }
    if ["auth login", "not logged", "authentication", "401", "token"]
        .iter()
        .any(|hint| lower.contains(hint))
    {
        return json!({
            "error": "GitHub CLI is not signed in. Run gh auth login in Terminal, then try again."
        });
    }
    let message = if raw.is_empty() {
        "Could not create the GitHub issue.".to_owned()
    } else {
        raw.chars().take(400).collect()
    };
    json!({ "error": message })
}

pub fn parse_repo(url_str: &str) -> String {
    let Ok(url) = Url::parse(url_str) else {
        return DEFAULT_REPO.to_owned();
    };
    let Some(mut segments) = url.path_segments() else {
        return DEFAULT_REPO.to_owned();
    };
    let owner = segments.next().unwrap_or("");
    let repo = segments.next().unwrap_or("");
    if owner.is_empty() || repo.is_empty() {
        return DEFAULT_REPO.to_owned();
    }
    let clean_repo = repo.strip_suffix(".git").unwrap_or(repo);
    format!("{owner}/{clean_repo}")
}

fn redact_bearer(input: &str) -> String {
    let Ok(re) = Regex::new(r"Bearer\s+[A-Za-z0-9._~+/=-]+") else {
        return input.to_owned();
    };
    re.replace_all(input, "Bearer [REDACTED]").into_owned()
}

async fn default_run_gh(args: Vec<String>) -> ProcessOutput {
    let future = tokio::process::Command::new("gh").args(&args).output();
    match tokio::time::timeout(Duration::from_secs(30), future).await {
        Ok(Ok(out)) => ProcessOutput {
            status: out.status.code().unwrap_or(1),
            stdout: String::from_utf8_lossy(&out.stdout).into_owned(),
            stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
        },
        Ok(Err(err)) => ProcessOutput {
            status: if err.kind() == std::io::ErrorKind::NotFound {
                127
            } else {
                1
            },
            stdout: String::new(),
            stderr: err.to_string(),
        },
        Err(_) => ProcessOutput {
            status: 124,
            stdout: String::new(),
            stderr: "gh command timed out".to_owned(),
        },
    }
}
