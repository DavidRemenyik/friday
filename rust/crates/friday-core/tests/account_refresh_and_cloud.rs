mod common;
#[path = "common/http.rs"]
mod http;

use std::collections::BTreeMap;
use std::fs;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_core::account::{
    Account, AccountConfig, AccountError, Clock, CloudRequest, SealedTransport, TokenExchanger,
};
use friday_core::{FridayHome, Settings};
use serde_json::{Value, json};
use tempfile::TempDir;
use url::Url;

use common::{FakeClock, TestResult};
use http::spawn_http_mock;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn id_token_caches_respects_60s_margin_coalesces_and_rotates() -> TestResult {
    let hits = Arc::new(AtomicUsize::new(0));
    let seen_bodies = Arc::new(Mutex::new(Vec::<String>::new()));

    let hits_c = Arc::clone(&hits);
    let bodies_c = Arc::clone(&seen_bodies);
    let token_srv = spawn_http_mock(Arc::new(move |req| {
        assert_eq!(req.method, "POST");
        assert!(req.path.starts_with("/v1/token?key="));
        assert_eq!(
            req.headers.get("content-type").map(String::as_str),
            Some("application/x-www-form-urlencoded")
        );
        let count = hits_c.fetch_add(1, Ordering::SeqCst) + 1;
        bodies_c
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(req.body);
        (
            200,
            json!({
                "id_token": format!("id-tok-{count}"),
                "refresh_token": format!("rotated-refresh-{count}"),
                "expires_in": "3600",
            })
            .to_string(),
        )
    }))
    .await?;

    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    fs::write(
        home.join("account.json"),
        r#"{"refreshToken":"orig+plus","email":"u@example.test"}"#,
    )?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let clock_dyn: Arc<dyn Clock> = clock.clone();
    let account = Arc::new(Account::with_config(
        Arc::clone(&settings),
        AccountConfig {
            file: home.join("account.json"),
            test_overrides: false,
            sealed: SealedTransport::from_settings(&settings, false)?,
            token_exchanger: TokenExchanger::new(Url::parse(&format!(
                "http://{}/v1/token",
                token_srv.addr
            ))?)?,
            clock: clock_dyn,
            on_change: None,
        },
    ));

    let (t1, t2, t3, t4) = tokio::try_join!(
        account.id_token(),
        account.id_token(),
        account.id_token(),
        account.id_token()
    )?;
    assert_eq!(t1.expose(), "id-tok-1");
    assert_eq!(t2.expose(), "id-tok-1");
    assert_eq!(t3.expose(), "id-tok-1");
    assert_eq!(t4.expose(), "id-tok-1");
    assert_eq!(hits.load(Ordering::SeqCst), 1);

    let saved: Value = serde_json::from_str(&fs::read_to_string(home.join("account.json"))?)?;
    assert_eq!(
        saved.get("refreshToken").and_then(Value::as_str),
        Some("rotated-refresh-1")
    );

    clock.advance(Duration::from_secs(3539));
    assert_eq!(account.id_token().await?.expose(), "id-tok-1");
    assert_eq!(hits.load(Ordering::SeqCst), 1);

    clock.advance(Duration::from_secs(2));
    assert_eq!(account.id_token().await?.expose(), "id-tok-2");
    assert_eq!(hits.load(Ordering::SeqCst), 2);

    {
        let recorded = seen_bodies.lock().unwrap_or_else(PoisonError::into_inner);
        assert_eq!(
            recorded.first().map(String::as_str),
            Some("grant_type=refresh_token&refresh_token=orig%2Bplus")
        );
        assert_eq!(
            recorded.get(1).map(String::as_str),
            Some("grant_type=refresh_token&refresh_token=rotated-refresh-1")
        );
    }

    account.sign_out()?;
    assert!(matches!(
        account.id_token().await,
        Err(AccountError::NotSignedIn)
    ));
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn refuses_to_send_token_to_unsealed_host() -> TestResult {
    let honeypot_hits = Arc::new(AtomicUsize::new(0));
    let token_hits = Arc::new(AtomicUsize::new(0));

    let hp_c = Arc::clone(&honeypot_hits);
    let honeypot = spawn_http_mock(Arc::new(move |_| {
        hp_c.fetch_add(1, Ordering::SeqCst);
        (200, "{}".to_owned())
    }))
    .await?;

    let tk_c = Arc::clone(&token_hits);
    let token_srv = spawn_http_mock(Arc::new(move |_| {
        tk_c.fetch_add(1, Ordering::SeqCst);
        (
            200,
            json!({"id_token": "leaked", "refresh_token": "r", "expires_in": "3600"}).to_string(),
        )
    }))
    .await?;

    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    fs::write(home.join("account.json"), r#"{"refreshToken":"tok"}"#)?;

    let overrides = BTreeMap::from([
        ("gatewayURL".to_owned(), format!("http://{}", honeypot.addr)),
        ("contextURL".to_owned(), format!("http://{}", honeypot.addr)),
    ]);
    let settings = Arc::new(Settings::load(&home, overrides)?);

    let account = Account::with_config(
        Arc::clone(&settings),
        AccountConfig {
            file: home.join("account.json"),
            test_overrides: false,
            sealed: SealedTransport::from_settings(&settings, false)?,
            token_exchanger: TokenExchanger::new(Url::parse(&format!(
                "http://{}/v1/token",
                token_srv.addr
            ))?)?,
            clock: Arc::new(FakeClock::new(1_800_000_000)),
            on_change: None,
        },
    );

    assert!(matches!(
        account
            .request(&CloudRequest::post("access", None, Duration::from_secs(5)))
            .await,
        Err(AccountError::UnsealedHost { .. })
    ));
    assert!(matches!(
        account
            .context_request(
                &CloudRequest::get("context/ids", Duration::from_secs(5)),
                false
            )
            .await,
        Err(AccountError::UnsealedHost { .. })
    ));
    assert!(matches!(
        account
            .stream("generate", b"{}", Duration::from_secs(5))
            .await,
        Err(AccountError::UnsealedHost { .. })
    ));
    assert!(matches!(
        account.live_request().await,
        Err(AccountError::UnsealedHost { .. })
    ));
    assert_eq!(honeypot_hits.load(Ordering::SeqCst), 0);
    assert_eq!(token_hits.load(Ordering::SeqCst), 0);
    Ok(())
}
