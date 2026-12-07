use std::collections::BTreeMap;
#[cfg(unix)]
use std::fs;
use std::path::Path;

use serde_json::{Value, json};
use tempfile::TempDir;

use crate::account::SecretString;
use crate::home::FridayHome;
use crate::model;
use crate::services::{
    DEFAULT_FIREBASE_API_KEY, DEFAULT_GATEWAY_URL, firebase_api_key, gateway_url,
};
use crate::settings::Settings;

use super::backend_anthropic::anthropic_request_body;
use super::backend_openai::build_openai_request;
use super::openai_translate::openai_request_body;
use super::selftest_http::check_mock_http_roundtrips;
use super::selftest_omo::{
    check_omo_chatgpt_fixtures, check_omo_claude_fixtures, check_response_translations,
};
use super::{
    Backend, OPENAI_DRIVE_MODEL, Provider, ProviderConfig, ProviderSettings, realtime_model_name,
    reasoning_effort, resolve_model,
};

pub async fn provider_selftest(home: &FridayHome, settings: &Settings) -> bool {
    if !check_gateway_overrides(settings) {
        println!("provider selftest: gateway override check failed");
        return false;
    }
    if !check_storage_and_capabilities(home) {
        println!("provider selftest: storage/capability check failed");
        return false;
    }
    if !check_request_translations() {
        println!("provider selftest: request translation check failed");
        return false;
    }
    if !check_response_translations() {
        println!("provider selftest: response translation check failed");
        return false;
    }
    if !check_omo_chatgpt_fixtures() {
        println!("provider selftest: ChatGPT fixture check failed");
        return false;
    }
    if !check_omo_claude_fixtures() {
        println!("provider selftest: Claude fixture check failed");
        return false;
    }
    if model::extract_json("```json\n{\"ok\":true,\"n\":42}\n```")
        .and_then(|v| v.get("n")?.as_i64())
        != Some(42)
    {
        println!("provider selftest: JSON fence extraction failed");
        return false;
    }
    check_mock_http_roundtrips(home).await
}

fn check_gateway_overrides(settings: &Settings) -> bool {
    let saved_gw = settings.custom_gateway_url();
    let saved_fb = settings.custom_firebase_api_key();
    let _restore = scopeguard::guard((saved_gw, saved_fb), |(gw, fb)| {
        let _r1 = settings.set_custom_gateway_url(&gw);
        let _r2 = settings.set_custom_firebase_api_key(&fb);
    });
    let _c1 = settings.set_custom_gateway_url("");
    let _c2 = settings.set_custom_firebase_api_key("");
    if gateway_url(settings).map(|u| u.as_str().trim_end_matches('/').to_owned())
        != Some(DEFAULT_GATEWAY_URL.to_owned())
        || firebase_api_key(settings) != DEFAULT_FIREBASE_API_KEY
        || settings.using_custom_gateway()
    {
        return false;
    }
    let _c3 = settings.set_custom_gateway_url("http://127.0.0.1:8787");
    let _c4 = settings.set_custom_firebase_api_key("test-fb-key");
    gateway_url(settings).map(|u| u.as_str().trim_end_matches('/').to_owned())
        == Some("http://127.0.0.1:8787".to_owned())
        && firebase_api_key(settings) == "test-fb-key"
        && settings.using_custom_gateway()
}

fn make_provider(file: &Path, dir: &Path, omo_google_key: Option<&str>) -> Option<Provider> {
    match Provider::new(ProviderConfig {
        file: file.to_path_buf(),
        env: BTreeMap::new(),
        user_home: dir.to_path_buf(),
        cwd: dir.to_path_buf(),
        omo_google_key: omo_google_key.map(SecretString::new),
        account: None,
    }) {
        Ok(p) => Some(p),
        Err(err) => {
            println!("provider selftest: Provider::new failed: {err}");
            None
        }
    }
}

fn check_storage_and_capabilities(home: &FridayHome) -> bool {
    let Ok(dir) = TempDir::new_in(home.path()) else {
        println!("provider selftest: TempDir::new_in failed");
        return false;
    };
    let file = dir.path().join("provider-selftest.json");
    let Some(store) = make_provider(&file, dir.path(), None) else {
        return false;
    };
    if store.readiness().backend != Backend::Cloud || store.readiness().uses_own_key_ready {
        println!(
            "provider selftest: default backend check failed: {:?}",
            store.readiness()
        );
        return false;
    }
    let Some(omo) = make_provider(
        &dir.path().join("provider-omo.json"),
        dir.path(),
        Some("AIza-omo"),
    ) else {
        return false;
    };
    if omo.readiness().backend != Backend::Gemini
        || omo.effective_gemini_key().expose() != "AIza-omo"
        || !omo.readiness().uses_own_key_ready
    {
        println!("provider selftest: omo google key check failed");
        return false;
    }
    let mut own = omo.settings();
    own.gemini_key = SecretString::new("AIza-own");
    omo.set_settings(own);
    if omo.effective_gemini_key().expose() != "AIza-own" {
        println!("provider selftest: saved gemini key override failed");
        return false;
    }
    store.set_settings(ProviderSettings {
        backend: Backend::OpenAI,
        text_key: SecretString::new("sk-test"),
        ..ProviderSettings::default()
    });
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let mode = fs::metadata(&file)
            .ok()
            .map(|m| m.permissions().mode() & 0o777);
        if mode != Some(0o600) {
            println!("provider selftest: mode={mode:?}");
            return false;
        }
    }
    let Some(reloaded) = make_provider(&file, dir.path(), None) else {
        return false;
    };
    check_openai_capabilities(&reloaded)
}

fn check_openai_capabilities(reloaded: &Provider) -> bool {
    let r = reloaded.readiness();
    let rt = reloaded.realtime_request(&realtime_model_name(""));
    let searching = build_openai_request(
        &reloaded.snapshot(),
        "gpt-4.1",
        &json!({ "tools": [{ "googleSearch": {} }] }),
        false,
    );
    let has_search = searching.is_ok_and(|req| {
        req.payload
            .get("tools")
            .and_then(Value::as_array)
            .is_some_and(|tools| {
                tools.iter().any(|t| {
                    t.pointer("/function/name").and_then(Value::as_str) == Some("web_search")
                })
            })
    });
    if r.backend != Backend::OpenAI
        || !r.uses_own_key_ready
        || !r.can_talk
        || !r.uses_openai_voice
        || !r.uses_openai_drive
        || !r.can_use_computer_use
        || resolve_model(OPENAI_DRIVE_MODEL, &reloaded.snapshot()) != OPENAI_DRIVE_MODEL
        || reasoning_effort("gpt-5.4-mini") != Some("none")
        || reasoning_effort("gpt-5-nano") != Some("minimal")
        || reasoning_effort("gpt-4.1").is_some()
        || !rt.as_ref().is_ok_and(|req| {
            req.url.as_str() == "wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1-mini"
                && req.authorization.expose() == "Bearer sk-test"
        })
        || !has_search
    {
        return false;
    }
    let mut with_gem = reloaded.settings();
    with_gem.gemini_key = SecretString::new("AIza-test");
    reloaded.set_settings(with_gem);
    let r2 = reloaded.readiness();
    r2.can_talk && !r2.uses_openai_voice && !r2.uses_openai_drive && r2.can_use_computer_use
}

fn check_request_translations() -> bool {
    let gemini_req = json!({
        "systemInstruction": { "parts": [{ "text": "Be brief." }] },
        "contents": [
            { "role": "user", "parts": [{ "text": "Open Safari" }, { "inlineData": { "mimeType": "image/jpeg", "data": "AA==" } }] },
            { "role": "model", "parts": [{ "functionCall": { "id": "c1", "name": "open_app", "args": { "name": "Safari" } } }] },
            { "role": "user", "parts": [{ "functionResponse": { "id": "c1", "name": "open_app", "response": { "status": "ok" } } }] },
        ],
        "tools": [{
            "functionDeclarations": [{
                "name": "open_app",
                "description": "Open an app",
                "parameters": { "type": "OBJECT", "properties": { "name": { "type": "STRING" } }, "required": ["name"] }
            }]
        }],
        "generationConfig": { "responseMimeType": "application/json" }
    });
    let oa = openai_request_body("gpt-4.1", &gemini_req, false);
    let oa_roles: Vec<&str> = oa
        .get("messages")
        .and_then(Value::as_array)
        .map(|arr| arr.iter().filter_map(|m| m.get("role")?.as_str()).collect())
        .unwrap_or_default();
    let an = anthropic_request_body("claude-sonnet-4-5", &gemini_req, false);
    let an_roles: Vec<&str> = an
        .get("messages")
        .and_then(Value::as_array)
        .map(|arr| arr.iter().filter_map(|m| m.get("role")?.as_str()).collect())
        .unwrap_or_default();
    oa.pointer("/tools/0/function/parameters/type")
        .and_then(Value::as_str)
        == Some("object")
        && oa_roles == ["system", "user", "assistant", "tool"]
        && oa.pointer("/response_format/type").and_then(Value::as_str) == Some("json_object")
        && an
            .pointer("/tools/0/input_schema/type")
            .and_then(Value::as_str)
            == Some("object")
        && an
            .get("system")
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("Be brief."))
        && an_roles == ["user", "assistant", "user"]
}
