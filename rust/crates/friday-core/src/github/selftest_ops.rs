use std::sync::PoisonError;
use std::time::Duration;

use serde_json::{Value, json};

use crate::connections::turns::UserTurns;

use super::GitHub;
use super::selftest::{TestClock, check};
use super::selftest_mock::GitHubMockServer;

pub(super) async fn verify_reads_and_comment(
    ok: &mut bool,
    github: &GitHub,
    server: &GitHubMockServer,
    clock: &TestClock,
    turns: &UserTurns,
) {
    let inbox = github.run("github_inbox", &json!({})).await;
    let first = inbox.pointer("/notifications/0");
    check(
        ok,
        first.and_then(|v| v.get("ref")).and_then(Value::as_str) == Some("acme/app#42")
            && first.and_then(|v| v.get("reason")).and_then(Value::as_str)
                == Some("review_requested"),
        "inbox",
    );
    let first_auth = server
        .calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .first()
        .map(|c| c.auth.clone());
    check(
        ok,
        first_auth.as_deref() == Some("Bearer good"),
        "saved token wins over the CLI",
    );

    let work = github.run("github_my_work", &json!({})).await;
    check(
        ok,
        work.pointer("/review_requested/0/kind")
            .and_then(Value::as_str)
            == Some("pull request")
            && work
                .pointer("/assigned_issues/0/ref")
                .and_then(Value::as_str)
                == Some("acme/app#7"),
        "my work",
    );

    let read = github
        .run("github_read", &json!({ "ref": "acme/app#42" }))
        .await;
    check(
        ok,
        read.get("kind").and_then(Value::as_str) == Some("pull request")
            && read.get("ci").and_then(Value::as_str) == Some("failing")
            && read
                .get("latest_comments")
                .and_then(Value::as_array)
                .map(Vec::len)
                == Some(1)
            && read.get("branches").and_then(Value::as_str) == Some("fix-login → main"),
        "read pull request",
    );

    server
        .calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clear();
    verify_comment_and_missing(ok, github, server, clock, turns).await;
}

async fn verify_comment_and_missing(
    ok: &mut bool,
    github: &GitHub,
    server: &GitHubMockServer,
    clock: &TestClock,
    turns: &UserTurns,
) {
    let ask = github
        .run(
            "github_comment",
            &json!({ "ref": "acme/app#42", "text": "Thanks!" }),
        )
        .await;
    let no_post_1 = server
        .calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .iter()
        .all(|c| c.method != "POST");
    check(
        ok,
        ask.get("ask").is_some() && no_post_1,
        "comment asks first",
    );
    let early = github
        .run(
            "github_comment",
            &json!({ "ref": "acme/app#42", "text": "Thanks!" }),
        )
        .await;
    let no_post_2 = server
        .calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .iter()
        .all(|c| c.method != "POST");
    check(
        ok,
        early.get("ask").is_some() && no_post_2,
        "no post without the user answering",
    );
    let t = clock.advance(5);
    turns.heard_at(t + Duration::from_secs(1));
    let posted = github
        .run(
            "github_comment",
            &json!({ "ref": "acme/app#42", "text": "Thanks!" }),
        )
        .await;
    let last_call = server
        .calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .last()
        .cloned();
    check(
        ok,
        posted.get("done").is_some()
            && last_call.as_ref().map(|c| c.method.as_str()) == Some("POST")
            && last_call
                .as_ref()
                .and_then(|c| c.body.as_ref())
                .and_then(|b| b.get("body"))
                .and_then(Value::as_str)
                == Some("Thanks!"),
        "comment posts after yes",
    );
    let changed = github
        .run(
            "github_comment",
            &json!({ "ref": "acme/app#42", "text": "Other" }),
        )
        .await;
    check(
        ok,
        changed.get("ask").is_some(),
        "different text asks again",
    );

    let missing = github
        .run("github_read", &json!({ "ref": "acme/app#999" }))
        .await;
    check(
        ok,
        missing
            .get("error")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("can't see it")),
        "404 explained",
    );
}
