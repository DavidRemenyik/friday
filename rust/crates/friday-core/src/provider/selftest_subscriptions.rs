use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::Duration;

use friday_setup::config::{OMO_CHATGPT_MODEL, OMO_CLAUDE_MODEL, WORKER_MODEL};
use friday_setup::prompts::SUBSCRIPTION_CHECK;
use serde_json::{Value, json};

use crate::account::Account;
use crate::home::FridayHome;
use crate::model;
use crate::settings::Settings;

use super::backend_omo_chatgpt::{CodexEvents, request_body as chatgpt_request_body};
use super::backend_omo_claude::{command as claude_command, parse_reply as claude_parse_reply};
use super::types::Backend;
use super::{Provider, ProviderConfig, ProviderSettings};

pub fn parse_omo_subscription_backend(raw: &str) -> Option<Backend> {
    let backend: Backend = serde_json::from_value(Value::String(raw.to_owned())).ok()?;
    backend.uses_omo_sign_in().then_some(backend)
}

pub async fn omo_subscriptions_selftest(
    home: &FridayHome,
    settings: &Arc<Settings>,
    args: &[String],
) -> bool {
    let explicit = args
        .iter()
        .find(|a| !a.starts_with('-'))
        .map(String::as_str);
    if let Some(raw) = explicit {
        return run_live_subscription_check(home, settings, raw).await;
    }
    run_offline_subscription_selftest()
}

async fn run_live_subscription_check(
    home: &FridayHome,
    settings: &Arc<Settings>,
    raw: &str,
) -> bool {
    let Some(backend) = parse_omo_subscription_backend(raw) else {
        eprintln!("omo-subscriptions: unknown or non-omo backend '{raw}'");
        return false;
    };
    let Ok(account) = Account::from_home_and_settings(home, Arc::clone(settings)) else {
        return false;
    };
    let Ok(provider) = Provider::new(ProviderConfig {
        file: home.join("provider.json"),
        env: BTreeMap::new(),
        user_home: dirs::home_dir().unwrap_or_default(),
        cwd: std::env::current_dir().unwrap_or_default(),
        omo_google_key: None,
        account: Some(Arc::new(account)),
    }) else {
        return false;
    };
    provider.set_settings(ProviderSettings {
        backend,
        ..ProviderSettings::default()
    });
    let body = json!({
        "contents": [{ "role": "user", "parts": [{ "text": SUBSCRIPTION_CHECK }] }]
    });
    match provider
        .generate(WORKER_MODEL, &body, Duration::from_secs(30))
        .await
    {
        Ok(reply) => model::text(model::content(&reply)).trim() == "OK",
        Err(err) => {
            eprintln!("omo-subscriptions ({raw}): {err}");
            false
        }
    }
}

fn run_offline_subscription_selftest() -> bool {
    if parse_omo_subscription_backend("omoChatGPT") != Some(Backend::OmoChatGPT)
        || parse_omo_subscription_backend("omoClaude") != Some(Backend::OmoClaude)
        || parse_omo_subscription_backend("fridayCloud").is_some()
        || parse_omo_subscription_backend("gemini").is_some()
        || parse_omo_subscription_backend("unknown").is_some()
    {
        return false;
    }
    let body = json!({
        "contents": [{ "role": "user", "parts": [{ "text": SUBSCRIPTION_CHECK }] }]
    });
    let chatgpt_req = chatgpt_request_body(OMO_CHATGPT_MODEL, &body);
    let has_prompt = chatgpt_req
        .pointer("/input/0/content/0/text")
        .and_then(Value::as_str)
        == Some(SUBSCRIPTION_CHECK);
    if !has_prompt {
        return false;
    }
    let mut events = CodexEvents::new();
    let mut parts = Vec::new();
    for line in [
        "event: response.output_text.delta",
        r#"data: {"type":"response.output_text.delta","delta":"OK"}"#,
        r#"data: {"type":"response.completed","response":{"usage":{"input_tokens":4,"output_tokens":1,"total_tokens":5}}}"#,
    ] {
        let Ok(parsed) = events.parse(line) else {
            return false;
        };
        if let Some(chunk) = parsed
            && let Some(arr) = model::content(&chunk)
                .and_then(|c| c.get("parts"))
                .and_then(Value::as_array)
        {
            parts.extend(arr.iter().cloned());
        }
    }
    let chatgpt_ok =
        events.completed() && model::text(Some(&json!({ "parts": &parts }))).trim() == "OK";
    let claude_call = claude_command(OMO_CLAUDE_MODEL, &body);
    let claude_parsed = claude_parse_reply(
        r#"{"type":"result","subtype":"success","is_error":false,"result":"OK\n"}"#,
    );
    let claude_ok = claude_call.input.contains(SUBSCRIPTION_CHECK)
        && claude_parsed.is_ok_and(|v| model::text(model::content(&v)).trim() == "OK");
    chatgpt_ok && claude_ok
}
