#[path = "common/browser.rs"]
mod browser;
mod common;

use std::collections::BTreeMap;
use std::fs;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use friday_core::account::{
    Account, AccountChangeHook, AccountConfig, AccountError, Clock, Credentials, LiveRequest,
    Readiness, SealedTransport, SecretString, TokenExchanger,
};
use friday_core::{FridayHome, Settings};
use serde_json::Value;
use tempfile::TempDir;
use url::Url;

use browser::{CountingHook, RecordingBrowser};
use common::{FakeClock, TestResult};

fn make_account(
    home: &FridayHome,
    settings: Arc<Settings>,
    clock: Arc<FakeClock>,
    hook: Option<Arc<dyn AccountChangeHook>>,
) -> Result<Account, Box<dyn std::error::Error>> {
    let sealed = SealedTransport::from_settings(&settings, false)?;
    let clock: Arc<dyn Clock> = clock;
    let config = AccountConfig {
        file: home.join("account.json"),
        test_overrides: false,
        sealed,
        token_exchanger: TokenExchanger::default_firebase()?,
        clock,
        on_change: hook,
    };
    Ok(Account::with_config(settings, config))
}

fn query_state(url: &Url) -> Option<String> {
    url.query_pairs()
        .find(|(k, _)| k == "state")
        .map(|(_, v)| v.into_owned())
}

#[test]
fn reads_mac_account_json_fixture_and_writes_matching_schema() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let clock = Arc::new(FakeClock::new(1_800_000_000));

    let mac_fixture = r#"{"refreshToken":"fixture-mac-refresh","email":"alice@example.test"}"#;
    fs::write(home.join("account.json"), mac_fixture)?;

    let loaded = make_account(&home, Arc::clone(&settings), Arc::clone(&clock), None)?;
    assert!(loaded.is_signed_in());
    assert!(loaded.signed_in());
    assert_eq!(loaded.state().readiness, Readiness::Ready);
    assert_eq!(loaded.state().email.as_deref(), Some("alice@example.test"));
    assert_eq!(
        loaded.state().usage_text(),
        "Friday Cloud · Daily usage resets at midnight UTC."
    );

    fs::write(
        home.join("account.json"),
        r#"{"refreshToken":"fixture-no-email"}"#,
    )?;
    let no_email = make_account(&home, Arc::clone(&settings), Arc::clone(&clock), None)?;
    assert!(no_email.signed_in());
    assert_eq!(no_email.state().email, None);

    fs::write(
        home.join("account.json"),
        r#"{"refreshToken":"","email":null}"#,
    )?;
    let empty_token = make_account(&home, Arc::clone(&settings), Arc::clone(&clock), None)?;
    assert!(!empty_token.is_signed_in());

    let browser = RecordingBrowser::ok();
    let sign_in_url = empty_token.sign_in(&browser)?;
    let state_param = query_state(&sign_in_url).ok_or("missing state query param")?;
    let callback = Url::parse(&format!(
        "friday://auth?refresh_token=saved-tok&email=&state={state_param}"
    ))?;
    assert!(empty_token.handle_callback_url(&callback)?);

    let raw: Value = serde_json::from_str(&fs::read_to_string(home.join("account.json"))?)?;
    let obj = raw.as_object().ok_or("expected JSON object")?;
    assert_eq!(
        obj.get("refreshToken").and_then(Value::as_str),
        Some("saved-tok")
    );
    assert!(!obj.contains_key("refresh_token"));
    assert!(!obj.contains_key("email"));
    Ok(())
}

#[test]
fn account_file_has_owner_only_permissions_and_sign_out_deletes_it() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let hook = Arc::new(CountingHook(AtomicUsize::new(0)));
    let account = make_account(&home, settings, clock, Some(hook.clone()))?;

    let browser = RecordingBrowser::ok();
    let url = account.sign_in(&browser)?;
    let state_param = query_state(&url).ok_or("missing state")?;
    let callback = Url::parse(&format!(
        "friday://auth?refresh_token=perm-tok&email=bob@example.test&state={state_param}"
    ))?;
    assert!(account.handle_callback_url(&callback)?);

    let file = home.join("account.json");
    assert!(file.is_file());

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let mode = fs::metadata(&file)?.permissions().mode() & 0o777;
        assert_eq!(mode, 0o600, "expected mode 0600, got {mode:o}");
    }

    #[cfg(windows)]
    {
        let current_sid = friday_core::account::permissions::current_user_sid()?;
        let dacl = friday_core::account::permissions::inspect_owner_only_dacl(&file)?;
        assert!(dacl.dacl_protected, "DACL must block inherited ACEs");
        assert_eq!(dacl.trustee_sids, vec![current_sid]);
        for other in ["S-1-1-0", "S-1-5-11", "S-1-5-32-545", "S-1-5-32-544"] {
            assert!(!dacl.trustee_sids.iter().any(|sid| sid == other));
        }
    }

    account.sign_out()?;
    assert!(!file.exists());
    assert!(!account.is_signed_in());
    assert_eq!(account.state().readiness, Readiness::SignedOut);
    assert_eq!(account.state().email, None);
    assert_eq!(hook.0.load(Ordering::SeqCst), 2);
    Ok(())
}

#[tokio::test]
async fn sign_in_url_callback_validation_and_state_subscription() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let account = make_account(&home, settings, Arc::clone(&clock), None)?;
    let mut rx = account.subscribe_state();

    assert_eq!(rx.borrow().readiness, Readiness::SignedOut);
    assert_eq!(rx.borrow().usage_text(), "Sign in to use Friday Cloud.");

    let failing_browser = RecordingBrowser::failing("no desktop browser");
    assert!(matches!(
        account.sign_in(&failing_browser),
        Err(AccountError::BrowserOpenFailed { .. })
    ));
    let failed_state = failing_browser
        .urls()
        .first()
        .and_then(query_state)
        .ok_or("expected recorded URL")?;
    assert!(!account.handle_callback_url_str(&format!(
        "friday://auth?refresh_token=tok&state={failed_state}"
    ))?);

    let browser = RecordingBrowser::ok();
    let dest = account.sign_in(&browser)?;
    assert_eq!(dest.scheme(), "https");
    assert_eq!(dest.host_str(), Some("gateway.friday.vastveit.dev"));
    assert_eq!(dest.path(), "/signin");
    let state = query_state(&dest).ok_or("missing state")?;
    assert_eq!(state.len(), 64);
    assert!(
        state
            .bytes()
            .all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
    );

    for rejected in [
        format!("https://auth?refresh_token=tok&state={state}"),
        format!("friday://other?refresh_token=tok&state={state}"),
        format!("friday://auth?refresh_token=tok&state={}", "0".repeat(64)),
        format!("friday://auth?refresh_token=tok&state={state}&state={state}"),
        format!("friday://auth?refresh_token=a&refresh_token=b&state={state}"),
        format!("friday://auth?refresh_token=&state={state}"),
    ] {
        assert!(!account.handle_callback_url_str(&rejected)?);
    }

    clock.advance(Duration::from_secs(30 * 60 + 1));
    assert!(
        !account
            .handle_callback_url_str(&format!("friday://auth?refresh_token=tok&state={state}"))?
    );

    let fresh_state = query_state(&account.sign_in(&browser)?).ok_or("missing fresh state")?;
    let valid_cb =
        format!("friday://auth?refresh_token=real-tok&email=u@example.test&state={fresh_state}");
    assert!(account.handle_callback_url_str(&valid_cb)?);

    rx.changed().await?;
    assert_eq!(rx.borrow().readiness, Readiness::Ready);
    assert_eq!(rx.borrow().email.as_deref(), Some("u@example.test"));
    assert!(!account.handle_callback_url_str(&valid_cb)?);
    Ok(())
}

#[test]
fn token_holding_types_redact_secrets_in_debug_and_errors() -> TestResult {
    let sentinel = "SUPER_SECRET_TOKEN_XYZ_987654";
    let secret = SecretString::new(sentinel);
    let creds = Credentials {
        refresh_token: secret.clone(),
        email: Some("user@example.test".to_owned()),
    };
    let live = LiveRequest {
        url: Url::parse("wss://gateway.friday.vastveit.dev/v1/live")?,
        authorization: SecretString::new(format!("Bearer {sentinel}")),
    };

    for formatted in [
        format!("{secret:?}"),
        format!("{creds:?}"),
        format!("{live:?}"),
        format!("{}", AccountError::RefreshFailed),
        format!("{:?}", AccountError::RefreshFailed),
    ] {
        assert!(!formatted.contains(sentinel));
    }
    assert!(format!("{secret:?}").contains("REDACTED"));
    Ok(())
}

#[test]
fn state_follows_sign_in_and_sign_out_without_a_subscriber() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let clock = Arc::new(FakeClock::new(1_800_000_000));
    let account = make_account(&home, settings, clock, None)?;
    assert_eq!(account.state().readiness, Readiness::SignedOut);
    assert!(!account.signed_in());

    let browser = RecordingBrowser::ok();
    let state = query_state(&account.sign_in(&browser)?).ok_or("missing state")?;
    assert!(account.handle_callback_url_str(&format!(
        "friday://auth?refresh_token=real-tok&email=u@example.test&state={state}"
    ))?);
    assert_eq!(account.state().readiness, Readiness::Ready);
    assert!(account.signed_in());

    account.sign_out()?;
    assert_eq!(account.state().readiness, Readiness::SignedOut);
    assert!(!account.signed_in());
    Ok(())
}
