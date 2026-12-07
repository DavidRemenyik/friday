mod common;
#[path = "common/http.rs"]
mod http;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_cloud::SealedService;
use friday_core::account::{
    AccessStatus, Account, AccountConfig, AccountError, Clock, CloudRequest, Readiness,
    SealedTransport, SentInvite, TokenExchanger,
};
use friday_core::{FridayHome, Settings};
use serde_json::{Value, json};
use tempfile::TempDir;
use url::Url;

use common::{FakeClock, TestResult};
use http::{MockHttpServer, spawn_http_mock};

async fn spawn_gateway_mock(
    discovery_body: Arc<Mutex<String>>,
) -> Result<MockHttpServer, Box<dyn std::error::Error>> {
    let access_calls = Arc::new(AtomicUsize::new(0));
    spawn_http_mock(Arc::new(move |req| {
        assert_eq!(req.method, "POST");
        assert_eq!(
            req.headers.get("authorization").map(String::as_str),
            Some("Bearer id-tok-live")
        );
        match req.path.as_str() {
            "/v1/access" => {
                let status = if access_calls.fetch_add(1, Ordering::SeqCst) == 0 {
                    "waitlist"
                } else {
                    "approved"
                };
                (200, json!({ "access": status }).to_string())
            }
            "/v1/invites" => (
                200,
                json!({ "left": 2, "sent": [{ "email": "a@example.test", "joined": true }] })
                    .to_string(),
            ),
            "/v1/invites/send" => (
                200,
                json!({
                    "left": 1,
                    "sent": [
                        { "email": "a@example.test", "joined": true },
                        { "email": "b@example.test", "joined": false }
                    ]
                })
                .to_string(),
            ),
            "/v1/account/discovery" => {
                *discovery_body
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner) = req.body;
                (200, json!({ "ok": true }).to_string())
            }
            "/v1/generate" => (
                429,
                json!({ "error": { "message": "Daily usage limit reached" } }).to_string(),
            ),
            _ => (
                404,
                json!({ "error": { "message": "Not found" } }).to_string(),
            ),
        }
    }))
    .await
}

fn setup_gateway_account(
    home: &FridayHome,
    gw: &MockHttpServer,
    token_srv: &MockHttpServer,
    clock: Arc<FakeClock>,
) -> Result<Account, Box<dyn std::error::Error>> {
    fs::write(home.join("account.json"), r#"{"refreshToken":"keep-tok"}"#)?;
    let gw_url = Url::parse(&format!("http://{}", gw.addr))?;
    let overrides = BTreeMap::from([
        ("gatewayURL".to_owned(), gw_url.as_str().to_owned()),
        ("contextURL".to_owned(), gw_url.as_str().to_owned()),
    ]);
    let settings = Arc::new(Settings::load(home, overrides)?);
    let sealed =
        SealedTransport::with_services(vec![SealedService::new(gw_url, BTreeSet::new())], None)?;
    let clock_dyn: Arc<dyn Clock> = clock;
    Ok(Account::with_config(
        settings,
        AccountConfig {
            file: home.join("account.json"),
            test_overrides: true,
            sealed,
            token_exchanger: TokenExchanger::new(Url::parse(&format!(
                "http://{}/v1/token",
                token_srv.addr
            ))?)?,
            clock: clock_dyn,
            on_change: None,
        },
    ))
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn gateway_endpoints_update_waitlist_invites_discovery_and_errors() -> TestResult {
    let discovery_body = Arc::new(Mutex::new(String::new()));
    let gw = spawn_gateway_mock(Arc::clone(&discovery_body)).await?;
    let token_srv = spawn_http_mock(Arc::new(|_| {
        (
            200,
            json!({
                "id_token": "id-tok-live",
                "refresh_token": "keep-tok",
                "expires_in": "3600",
            })
            .to_string(),
        )
    }))
    .await?;

    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let account = setup_gateway_account(&home, &gw, &token_srv, Arc::clone(&clock))?;

    let mut rx = account.subscribe_state();
    assert_eq!(account.check_access().await?, AccessStatus::Waitlist);
    rx.changed().await?;
    assert_eq!(rx.borrow().readiness, Readiness::Waitlisted);
    assert!(rx.borrow().signed_in() && !rx.borrow().cloud_ready());
    assert!(rx.borrow().usage_text().contains("Friday Cloud list"));

    clock.advance(Duration::from_secs(10));
    assert_eq!(account.check_access().await?, AccessStatus::Approved);
    rx.changed().await?;
    assert_eq!(rx.borrow().readiness, Readiness::Ready);
    assert!(rx.borrow().cloud_ready());

    account.load_invites().await?;
    let invites = account.state().invites.ok_or("expected invites loaded")?;
    assert_eq!(invites.left, Some(2));
    assert_eq!(
        invites.sent,
        vec![SentInvite {
            email: "a@example.test".to_owned(),
            joined: true,
        }]
    );

    account.send_invite("b@example.test").await?;
    let updated = account.state().invites.ok_or("expected updated invites")?;
    assert_eq!(updated.left, Some(1));
    assert_eq!(updated.sent.len(), 2);

    let long_detail = format!("  {}  ", "x".repeat(250));
    account
        .report_discovery("friend", Some(&long_detail))
        .await?;
    let parsed_disc: Value = serde_json::from_str(
        &discovery_body
            .lock()
            .unwrap_or_else(PoisonError::into_inner),
    )?;
    assert_eq!(
        parsed_disc.get("channel").and_then(Value::as_str),
        Some("friend")
    );
    assert_eq!(
        parsed_disc
            .get("detail")
            .and_then(Value::as_str)
            .map(str::len),
        Some(200)
    );

    assert!(matches!(
        account
            .context_request(
                &CloudRequest::get("context/ids", Duration::from_secs(5)),
                true
            )
            .await,
        Err(AccountError::CloudContextPausedForLocalModel)
    ));

    let live = account.live_request().await?;
    assert_eq!(live.url.scheme(), "ws");
    assert_eq!(live.url.path(), "/v1/live");
    assert_eq!(live.authorization.expose(), "Bearer id-tok-live");

    let err = account
        .request(&CloudRequest::post(
            "generate",
            Some(b"{}"),
            Duration::from_secs(5),
        ))
        .await;
    assert!(matches!(
        err,
        Err(AccountError::ServiceError { status: 429, ref message })
            if message == "Daily usage limit reached"
    ));
    Ok(())
}

#[tokio::test]
async fn test_identity_requires_debug_overrides_http_context_and_test_prefix() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;

    let overrides = BTreeMap::from([
        ("contextURL".to_owned(), "http://127.0.0.1:8787".to_owned()),
        (
            "contextTestIdentity".to_owned(),
            "test:uid1:dev@example.test".to_owned(),
        ),
    ]);
    let settings = Arc::new(Settings::load(&home, overrides)?);
    let sealed = SealedTransport::from_settings(&settings, true)?;
    let with_overrides = Account::with_config(
        Arc::clone(&settings),
        AccountConfig {
            file: home.join("account.json"),
            test_overrides: true,
            sealed: sealed.clone(),
            token_exchanger: TokenExchanger::default_firebase()?,
            clock: Arc::new(FakeClock::new(1_800_000_000)),
            on_change: None,
        },
    );
    assert!(with_overrides.is_signed_in());
    assert_eq!(
        with_overrides.id_token().await?.expose(),
        "test:uid1:dev@example.test"
    );

    let without_overrides = Account::with_config(
        settings,
        AccountConfig {
            file: home.join("account.json"),
            test_overrides: false,
            sealed,
            token_exchanger: TokenExchanger::default_firebase()?,
            clock: Arc::new(FakeClock::new(1_800_000_000)),
            on_change: None,
        },
    );
    assert!(!without_overrides.is_signed_in());
    assert!(matches!(
        without_overrides.id_token().await,
        Err(AccountError::NotSignedIn)
    ));
    Ok(())
}
