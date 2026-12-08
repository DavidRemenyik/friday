use std::sync::Arc;

use friday_core::account::{Account, BrowserOpener};
use friday_core::log::Log;
use tauri::{AppHandle, Manager};
use tauri_plugin_opener::OpenerExt;
use url::Url;

pub(crate) struct TauriBrowserOpener {
    app: AppHandle,
}

impl TauriBrowserOpener {
    pub(crate) fn new(app: AppHandle) -> Self {
        Self { app }
    }
}

impl BrowserOpener for TauriBrowserOpener {
    fn open_url(&self, url: &Url) -> Result<(), String> {
        self.app
            .opener()
            .open_url(url.as_str(), None::<&str>)
            .map_err(|err| err.to_string())
    }
}

pub(crate) fn start_sign_in(app: &AppHandle) {
    let Some(account) = app.try_state::<Arc<Account>>() else {
        Log::write("signin: account state unavailable");
        return;
    };
    let opener = TauriBrowserOpener::new(app.clone());
    match account.sign_in(&opener) {
        Ok(_) => Log::write("signin: opened browser for Friday Cloud sign-in"),
        Err(err) => Log::write(&format!("signin: could not start sign-in: {err}")),
    }
}

pub(crate) fn sign_out(app: &AppHandle) {
    let Some(account) = app.try_state::<Arc<Account>>() else {
        Log::write("signin: account state unavailable");
        return;
    };
    match account.sign_out() {
        Ok(()) => Log::write("signin: signed out"),
        Err(err) => Log::write(&format!("signin: sign-out failed: {err}")),
    }
}

pub(crate) fn handle_auth_callback(app: &AppHandle, raw_url: &str) {
    let Some(account) = app.try_state::<Arc<Account>>() else {
        Log::write("signin: callback ignored (account state unavailable)");
        return;
    };
    let account = Arc::clone(&account);
    match account.handle_callback_url_str(raw_url) {
        Ok(true) => {
            Log::write("signin: callback accepted");
            tauri::async_runtime::spawn(async move {
                match account.check_access().await {
                    Ok(status) => Log::write(&format!("signin: access check ok ({status:?})")),
                    Err(err) => Log::write(&format!("signin: access check failed: {err}")),
                }
            });
        }
        Ok(false) => {
            Log::write("signin: callback refused (invalid or unmatched state)");
        }
        Err(err) => {
            Log::write(&format!("signin: callback error: {err}"));
        }
    }
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::path::PathBuf;
    use std::sync::{Arc, Mutex};
    use std::thread;

    use friday_core::account::{
        AccessStatus, Account, AccountConfig, BrowserOpener, SealedTransport, SystemClock,
        TokenExchanger,
    };
    use friday_core::home::FridayHome;
    use friday_core::settings::Settings;
    use url::Url;

    struct RecordingOpener {
        opened: Mutex<Vec<Url>>,
    }

    impl RecordingOpener {
        fn new() -> Self {
            Self {
                opened: Mutex::new(Vec::new()),
            }
        }

        fn last_state(&self) -> Option<String> {
            let guard = self.opened.lock().ok()?;
            let url = guard.last()?;
            url.query_pairs()
                .find(|(k, _)| k == "state")
                .map(|(_, v)| v.into_owned())
        }
    }

    impl BrowserOpener for RecordingOpener {
        fn open_url(&self, url: &Url) -> Result<(), String> {
            if let Ok(mut guard) = self.opened.lock() {
                guard.push(url.clone());
            }
            Ok(())
        }
    }

    struct TempScratch(PathBuf);

    impl TempScratch {
        fn new(label: &str) -> std::io::Result<Self> {
            let unique = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map_or(0, |d| d.as_nanos());
            let dir = std::env::temp_dir().join(format!(
                "friday-app-{label}-{}-{unique}",
                std::process::id()
            ));
            std::fs::create_dir_all(&dir)?;
            Ok(Self(dir))
        }
    }

    impl Drop for TempScratch {
        fn drop(&mut self) {
            let _removed = std::fs::remove_dir_all(&self.0).ok();
        }
    }

    fn spawn_stub_server(responses: Vec<&'static str>) -> Result<Url, Box<dyn std::error::Error>> {
        let listener = TcpListener::bind("127.0.0.1:0")?;
        let addr = listener.local_addr()?;
        thread::spawn(move || {
            for body in responses {
                if let Ok((mut stream, _)) = listener.accept() {
                    let mut buf = [0u8; 4096];
                    let _read = stream.read(&mut buf).ok();
                    let reply = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        body.len(),
                        body
                    );
                    let _wrote = stream.write_all(reply.as_bytes()).ok();
                }
            }
        });
        Ok(Url::parse(&format!("http://{addr}"))?)
    }

    #[tokio::test]
    async fn bad_state_is_refused_and_matching_state_accepts_and_checks_access()
    -> Result<(), Box<dyn std::error::Error>> {
        let scratch = TempScratch::new("signin-callback")?;
        let home = FridayHome::resolve_with(scratch.0.to_str(), None)?;

        let token_server = spawn_stub_server(vec![
            r#"{"id_token":"fake-id-token","refresh_token":"rot-refresh","expires_in":"3600"}"#,
        ])?;
        let gateway_server = spawn_stub_server(vec![r#"{"access":"approved"}"#])?;

        let mut overrides = BTreeMap::new();
        overrides.insert("gatewayURL".to_owned(), gateway_server.to_string());
        overrides.insert("firebaseAPIKey".to_owned(), "test-api-key".to_owned());
        let settings = Arc::new(Settings::load(&home, overrides)?);
        let config = AccountConfig {
            file: home.join("account.json"),
            test_overrides: true,
            sealed: SealedTransport::from_settings(&settings, true)?,
            token_exchanger: TokenExchanger::new(token_server)?,
            clock: Arc::new(SystemClock),
            on_change: None,
        };
        let account = Account::with_config(settings, config);
        let mut state_rx = account.subscribe_state();

        let opener = RecordingOpener::new();
        let _signin_url = account.sign_in(&opener)?;
        let expected_state = opener.last_state().ok_or("missing state in sign-in url")?;

        let bad = "friday://auth?state=wrong-state&refresh_token=tok&email=bad@example.com";
        assert!(!account.handle_callback_url_str(bad)?);
        assert!(!account.signed_in());

        let good = format!(
            "friday://auth?state={expected_state}&refresh_token=good-tok&email=user@example.com"
        );
        assert!(account.handle_callback_url_str(&good)?);
        assert!(state_rx.has_changed()?);
        let updated = state_rx.borrow_and_update().clone();
        assert!(updated.signed_in());
        assert!(account.signed_in());
        assert_eq!(account.state().email.as_deref(), Some("user@example.com"));

        let access = account.check_access().await?;
        assert_eq!(access, AccessStatus::Approved);
        Ok(())
    }
}
