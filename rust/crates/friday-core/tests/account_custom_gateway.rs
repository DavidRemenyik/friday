mod common;
#[path = "common/http.rs"]
mod http;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use friday_cloud::{SealedError, SealedService};
use friday_core::account::{
    Account, AccountConfig, AccountError, Clock, CloudRequest, GatewayMode, HostTrust,
    SealedTransport, TokenExchanger,
};
use friday_core::{FridayHome, Settings};
use serde_json::{Value, json};
use tempfile::TempDir;
use url::Url;

use common::{FakeClock, TestResult};
use http::{MockHttpServer, spawn_http_mock};

fn access_req() -> CloudRequest<'static> {
    CloudRequest::post("access", None, Duration::from_secs(5))
}

async fn spawn_token_mock(
    hits: Arc<AtomicUsize>,
) -> Result<MockHttpServer, Box<dyn std::error::Error>> {
    spawn_http_mock(Arc::new(move |_| {
        hits.fetch_add(1, Ordering::SeqCst);
        let body = json!({
            "id_token": "id-tok-custom",
            "refresh_token": "keep-tok",
            "expires_in": "3600",
        });
        (200, body.to_string())
    }))
    .await
}

fn make_prod_account(
    home: &FridayHome,
    settings: Arc<Settings>,
    sealed: SealedTransport,
    token_srv: &MockHttpServer,
    clock: Arc<FakeClock>,
) -> Result<Account, Box<dyn std::error::Error>> {
    fs::write(
        home.join("account.json"),
        r#"{"refreshToken":"keep-tok","email":"u@example.test"}"#,
    )?;
    let clock_dyn: Arc<dyn Clock> = clock;
    let endpoint = Url::parse(&format!("http://{}/v1/token", token_srv.addr))?;
    Ok(Account::with_config(
        settings,
        AccountConfig {
            file: home.join("account.json"),
            test_overrides: false,
            sealed,
            token_exchanger: TokenExchanger::new(endpoint)?,
            clock: clock_dyn,
            on_change: None,
        },
    ))
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn token_goes_to_user_stored_custom_gateway() -> TestResult {
    let custom_hits = Arc::new(AtomicUsize::new(0));
    let token_hits = Arc::new(AtomicUsize::new(0));
    let hits_c = Arc::clone(&custom_hits);
    let custom_gw = spawn_http_mock(Arc::new(move |req| {
        assert_eq!(req.method, "POST");
        assert_eq!(req.path, "/v1/access");
        assert_eq!(req.body, "");
        assert_eq!(
            req.headers.get("authorization").map(String::as_str),
            Some("Bearer id-tok-custom")
        );
        hits_c.fetch_add(1, Ordering::SeqCst);
        let body = json!({ "email": "u@example.test", "access": "approved" });
        (200, body.to_string())
    }))
    .await?;
    let token_srv = spawn_token_mock(Arc::clone(&token_hits)).await?;

    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let sealed = SealedTransport::from_settings(&settings, false)?;
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let account = make_prod_account(&home, settings, sealed, &token_srv, Arc::clone(&clock))?;
    let mut rx = account.subscribe_state();

    assert_eq!(rx.borrow().gateway_mode, GatewayMode::FridayCloudSealed);
    assert!(rx.borrow().is_sealed_gateway() && !rx.borrow().using_custom_gateway());

    let custom_url_str = format!("http://{}", custom_gw.addr);
    let custom_url = Url::parse(&custom_url_str)?;
    account.set_custom_gateway(&custom_url_str, "")?;
    rx.changed().await?;

    assert_eq!(rx.borrow().gateway_mode, GatewayMode::CustomGatewayUnsealed);
    assert!(rx.borrow().using_custom_gateway() && !rx.borrow().is_sealed_gateway());
    assert!(account.is_signed_in());
    assert!(!account.sealed().is_sealed_host(&custom_url));
    assert!(matches!(
        account.sealed().cloud().attest(&custom_url).await,
        Err(SealedError::NotSealedService { .. })
    ));

    clock.advance(Duration::from_secs(5));
    let reply = account.request(&access_req()).await?;
    let parsed: Value = serde_json::from_slice(&reply)?;
    assert_eq!(
        parsed.get("access").and_then(Value::as_str),
        Some("approved")
    );
    assert_eq!(custom_hits.load(Ordering::SeqCst), 1);
    assert_eq!(token_hits.load(Ordering::SeqCst), 1);
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn token_refused_for_unrelated_host_while_custom_gateway_is_set() -> TestResult {
    let honeypot_hits = Arc::new(AtomicUsize::new(0));
    let token_hits = Arc::new(AtomicUsize::new(0));
    let hp_c = Arc::clone(&honeypot_hits);
    let honeypot = spawn_http_mock(Arc::new(move |_| {
        hp_c.fetch_add(1, Ordering::SeqCst);
        (200, "{}".to_owned())
    }))
    .await?;
    let custom_gw = spawn_http_mock(Arc::new(|_| (200, "{}".to_owned()))).await?;
    let token_srv = spawn_token_mock(Arc::clone(&token_hits)).await?;

    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let sealed = SealedTransport::from_settings(&settings, false)?;
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let account = make_prod_account(&home, settings, sealed, &token_srv, clock)?;

    account.set_custom_gateway(&format!("http://{}", custom_gw.addr), "")?;

    let unrelated = Url::parse(&format!("http://{}", honeypot.addr))?;
    let err = account.request_at(&unrelated, &access_req()).await;
    assert!(matches!(err, Err(AccountError::UnsealedHost { .. })));
    assert_eq!(honeypot_hits.load(Ordering::SeqCst), 0);
    assert_eq!(token_hits.load(Ordering::SeqCst), 0);
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn sealed_hosts_still_require_pin_when_custom_gateway_is_set() -> TestResult {
    let custom_hits = Arc::new(AtomicUsize::new(0));
    let token_hits = Arc::new(AtomicUsize::new(0));
    let hits_c = Arc::clone(&custom_hits);
    let custom_gw = spawn_http_mock(Arc::new(move |_| {
        hits_c.fetch_add(1, Ordering::SeqCst);
        (200, json!({ "ok": true }).to_string())
    }))
    .await?;
    let sealed_listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let sealed_url = Url::parse(&format!(
        "https://127.0.0.1:{}",
        sealed_listener.local_addr()?.port()
    ))?;
    let token_srv = spawn_token_mock(Arc::clone(&token_hits)).await?;

    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let sealed = SealedTransport::with_services(
        vec![SealedService::new(sealed_url.clone(), BTreeSet::new())],
        None,
    )?;
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let account = make_prod_account(&home, Arc::clone(&settings), sealed, &token_srv, clock)?;

    let custom_url_str = format!("http://{}", custom_gw.addr);
    let custom_url = Url::parse(&custom_url_str)?;
    account.set_custom_gateway(&custom_url_str, "")?;

    assert_eq!(
        account
            .sealed()
            .ensure_allowed_host(&custom_url, &settings)?,
        HostTrust::UserConfiguredCustom
    );
    assert_eq!(
        account
            .sealed()
            .ensure_allowed_host(&sealed_url, &settings)?,
        HostTrust::Sealed
    );
    assert!(account.sealed().is_sealed_host(&sealed_url));
    assert!(!account.sealed().is_sealed_host(&custom_url));

    let _ok = account.request(&access_req()).await?;
    assert_eq!(custom_hits.load(Ordering::SeqCst), 1);

    drop(sealed_listener);
    let sealed_err = account
        .request_at(
            &sealed_url,
            &CloudRequest::post("access", None, Duration::from_secs(2)),
        )
        .await;
    assert!(matches!(sealed_err, Err(AccountError::Transport { .. })));
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn clearing_custom_gateway_setting_removes_allowance() -> TestResult {
    let custom_hits = Arc::new(AtomicUsize::new(0));
    let token_hits = Arc::new(AtomicUsize::new(0));
    let hits_c = Arc::clone(&custom_hits);
    let custom_gw = spawn_http_mock(Arc::new(move |_| {
        hits_c.fetch_add(1, Ordering::SeqCst);
        (200, json!({ "ok": true }).to_string())
    }))
    .await?;
    let token_srv = spawn_token_mock(Arc::clone(&token_hits)).await?;

    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let sealed = SealedTransport::from_settings(&settings, false)?;
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let account = make_prod_account(&home, settings, sealed, &token_srv, clock)?;
    let mut rx = account.subscribe_state();

    let custom_url_str = format!("http://{}", custom_gw.addr);
    let custom_url = Url::parse(&custom_url_str)?;
    account.set_custom_gateway(&custom_url_str, "")?;
    rx.changed().await?;
    assert!(rx.borrow().using_custom_gateway());

    let _ok = account.request_at(&custom_url, &access_req()).await?;
    assert_eq!(custom_hits.load(Ordering::SeqCst), 1);

    account.set_custom_gateway("", "")?;
    rx.changed().await?;
    assert_eq!(rx.borrow().gateway_mode, GatewayMode::FridayCloudSealed);
    assert!(!rx.borrow().using_custom_gateway() && rx.borrow().is_sealed_gateway());

    let refused = account.request_at(&custom_url, &access_req()).await;
    assert!(matches!(refused, Err(AccountError::UnsealedHost { .. })));
    assert_eq!(custom_hits.load(Ordering::SeqCst), 1);
    Ok(())
}
