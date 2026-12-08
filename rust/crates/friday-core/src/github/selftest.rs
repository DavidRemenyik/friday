use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{Value, json};
use url::Url;

use crate::account::auth::{Clock, build_ordinary_http_client};
use crate::account::{BrowserOpener, SecretString};
use crate::connections::turns::UserTurns;
use crate::home::FridayHome;
use crate::secrets::Secrets;

use super::read::parse_ref;
use super::selftest_mock::GitHubMockServer;
use super::selftest_ops::verify_reads_and_comment;
use super::{GitHub, TOKEN_KEY, TOKEN_PAGE_URL};

#[derive(Debug)]
pub(super) struct TestClock(Mutex<SystemTime>);

impl TestClock {
    fn new(secs: u64) -> Self {
        Self(Mutex::new(UNIX_EPOCH + Duration::from_secs(secs)))
    }

    pub(super) fn advance(&self, secs: u64) -> SystemTime {
        let mut guard = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        *guard += Duration::from_secs(secs);
        *guard
    }
}

impl Clock for TestClock {
    fn now(&self) -> SystemTime {
        *self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

#[derive(Debug, Default)]
struct RecordingOpener(Mutex<Vec<Url>>);

impl BrowserOpener for RecordingOpener {
    fn open_url(&self, url: &Url) -> Result<(), String> {
        self.0
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(url.clone());
        Ok(())
    }
}

pub(super) fn check(ok: &mut bool, cond: bool, label: &str) {
    println!("github: {} {label}", if cond { "ok" } else { "FAILED" });
    *ok = *ok && cond;
}

pub async fn github_selftest(home: &FridayHome) -> bool {
    let mut ok = true;
    let secrets = Arc::new(Secrets::for_home(home, true));
    secrets.write(TOKEN_KEY, "");
    let turns = Arc::new(UserTurns::new());
    let clock = Arc::new(TestClock::new(1_000_000));
    let browser = Arc::new(RecordingOpener::default());
    let cli_slot: Arc<Mutex<Option<String>>> = Arc::new(Mutex::new(None));
    let cli_ref = Arc::clone(&cli_slot);
    let Some(server) = GitHubMockServer::start().await else {
        return false;
    };
    let Ok(http) = build_ordinary_http_client() else {
        return false;
    };
    let github = GitHub::with_config(
        Arc::clone(&secrets),
        Arc::clone(&turns),
        clock.clone(),
        browser.clone(),
        http,
        server.api_base.clone(),
        Arc::new(move || {
            let val = cli_ref
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .clone()
                .map(SecretString::new);
            Box::pin(async move { val })
        }),
    );

    verify_parse_refs(&mut ok);
    let offline = github.run("github_inbox", &json!({})).await;
    let empty_calls = server
        .calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .is_empty();
    check(
        &mut ok,
        offline
            .get("error")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("isn't connected"))
            && empty_calls,
        "not connected: no request",
    );

    let opened_connect = github.connect().await;
    let opened_url = browser
        .0
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .last()
        .cloned();
    check(
        &mut ok,
        opened_connect.get("done").is_some()
            && opened_url.as_ref().map(Url::as_str) == Some(TOKEN_PAGE_URL),
        "connect opens GitHub token page when no token",
    );

    *cli_slot.lock().unwrap_or_else(PoisonError::into_inner) = Some("cli".to_owned());
    let via_cli = github.connect().await;
    check(
        &mut ok,
        via_cli
            .get("done")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("GitHub CLI")),
        "falls back to the gh sign-in",
    );

    check(
        &mut ok,
        github.save("bad").await.is_some() && secrets.read(TOKEN_KEY).is_none(),
        "refused token is not kept",
    );
    check(
        &mut ok,
        github.save("good").await.is_none()
            && secrets.read(TOKEN_KEY).as_ref().map(SecretString::expose) == Some("good"),
        "good token is saved",
    );
    server
        .calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clear();

    verify_reads_and_comment(&mut ok, &github, &server, &clock, &turns).await;

    github.disconnect();
    check(
        &mut ok,
        secrets.read(TOKEN_KEY).is_none(),
        "disconnect clears the token",
    );
    println!("github selftest: {}", if ok { "passed" } else { "failed" });
    ok
}

fn verify_parse_refs(ok: &mut bool) {
    check(
        ok,
        parse_ref("acme/app#42") == Some(("acme/app".to_owned(), 42)),
        "parse short ref",
    );
    check(
        ok,
        parse_ref("https://github.com/acme/app/pull/42/files") == Some(("acme/app".to_owned(), 42)),
        "parse pull URL",
    );
    check(
        ok,
        parse_ref("github.com/acme/app/issues/7") == Some(("acme/app".to_owned(), 7)),
        "parse issue URL",
    );
    check(
        ok,
        parse_ref("acme#4").is_none() && parse_ref("nonsense").is_none(),
        "parse rejects junk",
    );
}
