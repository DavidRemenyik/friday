use std::collections::BTreeMap;
use std::fs;
use std::sync::Arc;
use std::time::Duration;

use friday_core::account::{
    Account, AccountConfig, Credentials, SealedTransport, SecretString, SystemClock,
    TokenExchanger, credentials::store_credentials,
};
use friday_core::home::FridayHome;
use friday_core::provider::backend_openai::build_openai_request;
use friday_core::provider::omo_auth::ChatGPTAuth;
use friday_core::provider::{
    Backend, Provider, ProviderConfig, ProviderSettings, is_loopback, validate_loopback_endpoint,
};
use friday_core::settings::Settings;
use serde_json::json;
use tempfile::TempDir;
use url::Url;

type TestResult = Result<(), Box<dyn std::error::Error>>;

#[test]
fn provider_json_roundtrip_in_mac_format_and_redacted_debug() -> TestResult {
    let dir = TempDir::new()?;
    let file = dir.path().join("provider.json");
    let mac_fixture = r#"{
        "backend": "openai",
        "geminiKey": "AIza-secret-gem",
        "textKey": "sk-secret-oa",
        "baseURL": "",
        "chatModel": "gpt-4.1",
        "fastModel": "gpt-4.1-mini",
        "liveModel": "gpt-realtime-2.1-mini"
    }"#;
    fs::write(&file, mac_fixture)?;

    let provider = Provider::new(ProviderConfig {
        file: file.clone(),
        env: BTreeMap::new(),
        user_home: dir.path().to_path_buf(),
        cwd: dir.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    })?;
    let loaded = provider.settings();
    assert_eq!(loaded.backend, Backend::OpenAI);
    assert_eq!(loaded.gemini_key.expose(), "AIza-secret-gem");
    assert_eq!(loaded.text_key.expose(), "sk-secret-oa");
    assert_eq!(loaded.chat_model, "gpt-4.1");

    let snap = provider.snapshot();
    let built = build_openai_request(&snap, "gemini-4-hydrogen", &json!({}), false)?;
    let rt = provider.realtime_request("gpt-realtime-2.1-mini")?;
    let chatgpt = ChatGPTAuth {
        access: SecretString::new("jwt-secret-access"),
        refresh: SecretString::new("ref-secret-refresh"),
        account_id: "acct".to_owned(),
        expires: 9999.0,
    };

    for dump in [
        format!("{loaded:?}"),
        format!("{snap:?}"),
        format!("{built:?}"),
        format!("{rt:?}"),
        format!("{chatgpt:?}"),
    ] {
        assert!(!dump.contains("AIza-secret-gem"));
        assert!(!dump.contains("sk-secret-oa"));
        assert!(!dump.contains("jwt-secret-access"));
        assert!(!dump.contains("ref-secret-refresh"));
    }

    let mut updated = loaded;
    updated.chat_model = "gpt-4.1-updated".to_owned();
    provider.set_settings(updated);
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        assert_eq!(fs::metadata(&file)?.permissions().mode() & 0o777, 0o600);
    }
    let reloaded_raw = fs::read_to_string(&file)?;
    assert!(reloaded_raw.contains("\"chatModel\":\"gpt-4.1-updated\""));
    Ok(())
}

#[test]
fn loopback_only_rule_and_endpoint_lease_ownership() -> TestResult {
    assert!(is_loopback(&Url::parse("http://127.0.0.1:8080/v1")?));
    assert!(is_loopback(&Url::parse("http://localhost:11434/v1")?));
    assert!(is_loopback(&Url::parse("http://[::1]:8000/v1")?));
    assert!(!is_loopback(&Url::parse("https://127.0.0.1:8080/v1")?));
    assert!(!is_loopback(&Url::parse("http://192.168.1.2:8080/v1")?));
    assert!(!is_loopback(&Url::parse("https://example.com/v1")?));

    assert!(validate_loopback_endpoint("http://127.0.0.1:8080/v1").is_some());
    assert!(validate_loopback_endpoint("http://user:pass@127.0.0.1:8080/v1").is_none());
    assert!(validate_loopback_endpoint("http://127.0.0.1:8080/v1?x=1").is_none());
    assert!(validate_loopback_endpoint("http://127.0.0.1:8080/v1#frag").is_none());
    assert!(validate_loopback_endpoint("https://example.com/v1").is_none());

    let dir = TempDir::new()?;
    let provider = Provider::new(ProviderConfig {
        file: dir.path().join("provider.json"),
        env: BTreeMap::new(),
        user_home: dir.path().to_path_buf(),
        cwd: dir.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    })?;
    let mut rx = provider.subscribe_readiness();
    assert!(!rx.borrow().uses_local);

    let ok = provider.set_endpoint(
        &json!({ "url": "http://127.0.0.1:9999/v1", "model": "local-qwen" }),
        "ext-a",
    );
    assert_eq!(ok, json!({}));
    assert!(rx.has_changed()?);
    assert!(rx.borrow_and_update().uses_local);

    let stolen = provider.set_endpoint(
        &json!({ "url": "http://127.0.0.1:9998/v1", "model": "other" }),
        "ext-b",
    );
    assert!(stolen.get("error").is_some());

    provider.clear_endpoint("ext-b");
    assert!(provider.endpoint().is_some());
    provider.clear_endpoint("ext-a");
    assert!(provider.endpoint().is_none());
    assert!(!rx.borrow_and_update().uses_local);
    Ok(())
}

#[tokio::test]
async fn cloud_backend_refuses_unsealed_host_and_requires_account_transport() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(Some(dir.path().to_string_lossy().as_ref()), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);

    let account_file = home.join("account.json");
    store_credentials(
        &account_file,
        &Credentials {
            refresh_token: SecretString::new("fixture-refresh"),
            email: Some("test@example.test".to_owned()),
        },
    )?;

    let account = Arc::new(Account::with_config(
        Arc::clone(&settings),
        AccountConfig {
            file: account_file,
            test_overrides: false,
            sealed: SealedTransport::with_services(Vec::new(), None)?,
            token_exchanger: TokenExchanger::default_firebase()?,
            clock: Arc::new(SystemClock),
            on_change: None,
        },
    ));

    let provider = Provider::new(ProviderConfig {
        file: home.join("provider.json"),
        env: BTreeMap::new(),
        user_home: dir.path().to_path_buf(),
        cwd: dir.path().to_path_buf(),
        omo_google_key: None,
        account: Some(account),
    })?;
    provider.set_settings(ProviderSettings {
        backend: Backend::Cloud,
        ..ProviderSettings::default()
    });

    let err = provider
        .generate(
            "gemini-3.5-flash-lite",
            &json!({ "contents": [{ "role": "user", "parts": [{ "text": "hi" }] }] }),
            Duration::from_secs(5),
        )
        .await;
    assert!(err.is_err_and(|e| e.to_string().contains("unsealed host")));

    let no_account = Provider::new(ProviderConfig {
        file: dir.path().join("no-acc-provider.json"),
        env: BTreeMap::new(),
        user_home: dir.path().to_path_buf(),
        cwd: dir.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    })?;
    let no_acc_err = no_account
        .generate(
            "gemini-3.5-flash-lite",
            &json!({ "contents": [{ "role": "user", "parts": [{ "text": "hi" }] }] }),
            Duration::from_secs(5),
        )
        .await;
    assert!(no_acc_err.is_err_and(|e| e.to_string().contains("Sign in to Friday first")));
    Ok(())
}
