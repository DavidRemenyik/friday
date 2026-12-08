use std::fs;
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};

use crate::home::FridayHome;

use super::{IssueReporter, ProcessOutput, parse_repo};

pub async fn selftest(home: &FridayHome) -> bool {
    let log_file = home.join("issue-selftest.log");
    let sample_log = "12:00:00.000 startup ok\n12:00:01.000 Authorization: Bearer secret.jwt.token\n12:00:02.000 crash: sample error\n";
    if fs::write(&log_file, sample_log).is_err() {
        return false;
    }
    let calls: Arc<Mutex<Vec<Vec<String>>>> = Arc::new(Mutex::new(Vec::new()));
    let responses: Arc<Mutex<Vec<ProcessOutput>>> = Arc::new(Mutex::new(Vec::new()));
    let mut reporter = build_mock_reporter(log_file, Arc::clone(&calls), Arc::clone(&responses));
    if reporter.repo != "kristianvast/friday"
        || reporter
            .report(" ", "desc", "")
            .await
            .get("error")
            .is_none()
    {
        return false;
    }
    let declined = reporter.report("Mic glitch", "Audio cut out", "").await;
    if declined.get("created") != Some(&json!(false))
        || !calls
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .is_empty()
    {
        return false;
    }
    reporter.consent = Arc::new(|_, _, _| true);
    if !check_create_and_redact(&reporter, &calls).await {
        return false;
    }
    check_label_retry_and_auth(&reporter, &calls, &responses).await
}

fn build_mock_reporter(
    log_file: std::path::PathBuf,
    calls: Arc<Mutex<Vec<Vec<String>>>>,
    responses: Arc<Mutex<Vec<ProcessOutput>>>,
) -> IssueReporter {
    IssueReporter {
        repo: parse_repo("https://github.com/kristianvast/friday.git"),
        log_file,
        consent: Arc::new(|_, _, _| false),
        run_gh: Arc::new(move |args| {
            calls
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .push(args);
            let next = {
                let mut q = responses.lock().unwrap_or_else(PoisonError::into_inner);
                if q.is_empty() {
                    ProcessOutput {
                        status: 0,
                        stdout: "https://github.com/kristianvast/friday/issues/99\n".to_owned(),
                        stderr: String::new(),
                    }
                } else {
                    q.remove(0)
                }
            };
            Box::pin(async move { next })
        }),
    }
}

async fn check_create_and_redact(
    reporter: &IssueReporter,
    calls: &Arc<Mutex<Vec<Vec<String>>>>,
) -> bool {
    let created = reporter
        .report("Mic glitch", "Audio cut out on wake", "bug")
        .await;
    let body = {
        let recorded = calls.lock().unwrap_or_else(PoisonError::into_inner);
        let Some(first) = recorded.first() else {
            return false;
        };
        let Some(idx) = first.iter().position(|a| a == "--body") else {
            return false;
        };
        first.get(idx + 1).cloned().unwrap_or_default()
    };
    created.get("created") == Some(&json!(true))
        && created.get("url") == Some(&json!("https://github.com/kristianvast/friday/issues/99"))
        && body.contains("Audio cut out on wake")
        && body.contains("OS:")
        && body.contains("crash: sample error")
        && !body.contains("secret.jwt.token")
        && body.contains("Bearer [REDACTED]")
}

async fn check_label_retry_and_auth(
    reporter: &IssueReporter,
    calls: &Arc<Mutex<Vec<Vec<String>>>>,
    responses: &Arc<Mutex<Vec<ProcessOutput>>>,
) -> bool {
    calls.lock().unwrap_or_else(PoisonError::into_inner).clear();
    *responses.lock().unwrap_or_else(PoisonError::into_inner) = vec![
        ProcessOutput {
            status: 1,
            stdout: String::new(),
            stderr: "could not add label: 'nonexistent' not found".to_owned(),
        },
        ProcessOutput {
            status: 0,
            stdout: "https://github.com/kristianvast/friday/issues/100\n".to_owned(),
            stderr: String::new(),
        },
    ];
    let retried = reporter
        .report("Retry test", "Bad label", "nonexistent")
        .await;
    let retry_ok = {
        let recorded = calls.lock().unwrap_or_else(PoisonError::into_inner);
        recorded.len() == 2
            && recorded
                .get(1)
                .is_some_and(|second| !second.iter().any(|a| a == "--label"))
    };
    if retried.get("created") != Some(&json!(true)) || !retry_ok {
        return false;
    }
    calls.lock().unwrap_or_else(PoisonError::into_inner).clear();
    *responses.lock().unwrap_or_else(PoisonError::into_inner) = vec![ProcessOutput {
        status: 1,
        stdout: String::new(),
        stderr: "To get started with GitHub CLI, please run: gh auth login".to_owned(),
    }];
    let auth_err = reporter.report("Auth test", "Not logged in", "").await;
    auth_err
        .get("error")
        .and_then(Value::as_str)
        .is_some_and(|msg| msg.contains("gh auth login"))
}
