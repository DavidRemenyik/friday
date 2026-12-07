pub mod auth;
pub mod cloud;
mod cloud_config;
pub mod credentials;
mod endpoints;
pub mod error;
pub mod permissions;
mod refresh;
pub mod sealed_selftest;
mod state;

use std::fmt;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};

use tokio::sync::watch;
use url::Url;

use crate::home::FridayHome;
use crate::log::Log;
use crate::services::{firebase_api_key, gateway_url, valid_service_url};
use crate::settings::Settings;

pub use auth::{Clock, SystemClock, TokenExchanger};
pub use cloud::{CloudRequest, HostTrust, SealedTransport};
pub use credentials::{Credentials, SecretString};
pub use error::AccountError;
pub use sealed_selftest::sealed_selftest;
pub use state::{
    AccessStatus, AccountChangeHook, AccountState, BrowserOpener, GatewayMode, InvitesState,
    LiveRequest, Readiness, SentInvite, USAGE_SPENT,
};

use refresh::{RefreshContext, RefreshSlot, acquire_id_token};
use state::{AccountInner, compute_state, test_identity};

#[derive(Clone)]
pub struct AccountConfig {
    pub file: PathBuf,
    pub test_overrides: bool,
    pub sealed: SealedTransport,
    pub token_exchanger: TokenExchanger,
    pub clock: Arc<dyn Clock>,
    pub on_change: Option<Arc<dyn AccountChangeHook>>,
}

impl fmt::Debug for AccountConfig {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AccountConfig")
            .field("file", &self.file)
            .field("test_overrides", &self.test_overrides)
            .field("sealed", &self.sealed)
            .field("token_exchanger", &self.token_exchanger)
            .field("clock", &self.clock)
            .finish_non_exhaustive()
    }
}

pub struct Account {
    file: PathBuf,
    pub(crate) settings: Arc<Settings>,
    test_overrides: bool,
    pub(crate) sealed: SealedTransport,
    token_exchanger: TokenExchanger,
    clock: Arc<dyn Clock>,
    on_change: Option<Arc<dyn AccountChangeHook>>,
    pub(crate) inner: Mutex<AccountInner>,
    state_tx: watch::Sender<AccountState>,
}

impl fmt::Debug for Account {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Account")
            .field("file", &self.file)
            .field("state", &self.state())
            .finish_non_exhaustive()
    }
}

impl Account {
    pub fn from_home_and_settings(
        home: &FridayHome,
        settings: Arc<Settings>,
    ) -> Result<Self, AccountError> {
        let test_overrides = cfg!(debug_assertions);
        let config = AccountConfig {
            file: home.join("account.json"),
            test_overrides,
            sealed: SealedTransport::from_settings(&settings, test_overrides)?,
            token_exchanger: TokenExchanger::default_firebase()?,
            clock: Arc::new(SystemClock),
            on_change: None,
        };
        Ok(Self::with_config(settings, config))
    }

    pub fn with_config(settings: Arc<Settings>, config: AccountConfig) -> Self {
        let saved = credentials::load_credentials(&config.file);
        let inner = AccountInner {
            refresh_token: saved.as_ref().map(|c| c.refresh_token.clone()),
            email: saved.and_then(|c| c.email),
            waitlisted: false,
            invites: None,
            pending_state: None,
            refresh: RefreshSlot::default(),
        };
        let initial = compute_state(&inner, &settings, config.test_overrides);
        let (state_tx, _) = watch::channel(initial);
        Self {
            file: config.file,
            settings,
            test_overrides: config.test_overrides,
            sealed: config.sealed,
            token_exchanger: config.token_exchanger,
            clock: config.clock,
            on_change: config.on_change,
            inner: Mutex::new(inner),
            state_tx,
        }
    }

    pub fn state(&self) -> AccountState {
        self.state_tx.borrow().clone()
    }

    pub fn subscribe_state(&self) -> watch::Receiver<AccountState> {
        self.state_tx.subscribe()
    }

    pub fn is_signed_in(&self) -> bool {
        self.state_tx.borrow().has_credentials
    }

    pub fn signed_in(&self) -> bool {
        self.state_tx.borrow().signed_in()
    }

    pub fn refresh_gateway_state(&self) {
        let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        self.publish(&guard);
    }

    // Mirrors `AccountPage.saveGateway()` in `Sources/Friday/DashboardAccountPage.swift` L471-482:
    // updates the custom gateway/API key without signing out or clearing cached credentials.
    pub fn set_custom_gateway(
        &self,
        gateway_input: &str,
        firebase_api_key: &str,
    ) -> Result<(), AccountError> {
        let trimmed = gateway_input.trim();
        if !trimmed.is_empty() && valid_service_url(trimmed).is_none() {
            return Err(AccountError::InvalidGatewayAddress);
        }
        self.settings.set_custom_gateway_url(trimmed)?;
        self.settings
            .set_custom_firebase_api_key(firebase_api_key.trim())?;
        self.refresh_gateway_state();
        Ok(())
    }

    pub fn sealed(&self) -> &SealedTransport {
        &self.sealed
    }

    // Mirrors `Account.signIn()` in `Sources/Friday/Account.swift` L56-68.
    pub fn sign_in(&self, browser: &dyn BrowserOpener) -> Result<Url, AccountError> {
        let gateway = gateway_url(&self.settings).ok_or(AccountError::GatewayNotConfigured)?;
        let state = auth::generate_state()?;
        let destination = auth::build_sign_in_url(&gateway, &state)?;
        let expires = self.clock.now() + auth::SIGN_IN_STATE_TTL;
        {
            let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            guard.pending_state = Some(auth::PendingState {
                value: state,
                expires,
            });
        }
        if let Err(detail) = browser.open_url(&destination) {
            let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            guard.pending_state = None;
            return Err(AccountError::BrowserOpenFailed { detail });
        }
        Ok(destination)
    }

    pub fn handle_callback_url_str(&self, raw: &str) -> Result<bool, AccountError> {
        let Ok(url) = Url::parse(raw) else {
            return Ok(false);
        };
        self.handle_callback_url(&url)
    }

    // Mirrors `Account.handle(url:)` in `Sources/Friday/Account.swift` L136-156.
    pub fn handle_callback_url(&self, url: &Url) -> Result<bool, AccountError> {
        let now = self.clock.now();
        let parsed = {
            let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            let Some(pending) = guard.pending_state.as_ref() else {
                return Ok(false);
            };
            let Some(parsed) = auth::parse_callback_url(url, pending, now) else {
                return Ok(false);
            };
            parsed
        };

        let creds = Credentials {
            refresh_token: parsed.refresh_token.clone(),
            email: parsed.email.clone(),
        };
        if let Err(err) = credentials::store_credentials(&self.file, &creds) {
            Log::write(&format!("account: could not save the sign-in: {err}"));
            return Err(err);
        }

        {
            let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            guard.pending_state = None;
            guard.refresh.reset();
            guard.refresh_token = Some(parsed.refresh_token);
            guard.email = parsed.email;
            self.publish(&guard);
        }
        if let Some(hook) = &self.on_change {
            hook.account_changed();
        }
        Ok(true)
    }

    // Mirrors `Account.signOut()` in `Sources/Friday/Account.swift` L70-85.
    pub fn sign_out(&self) -> Result<(), AccountError> {
        if let Err(err) = credentials::remove_credentials(&self.file) {
            Log::write(&format!("account: sign-out failed: {err}"));
            return Err(err);
        }
        {
            let mut guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
            guard.pending_state = None;
            guard.refresh.reset();
            guard.refresh_token = None;
            guard.email = None;
            guard.waitlisted = false;
            guard.invites = None;
            self.publish(&guard);
        }
        if let Some(hook) = &self.on_change {
            hook.account_changed();
        }
        Ok(())
    }

    pub async fn id_token(&self) -> Result<SecretString, AccountError> {
        if let Some(identity) = test_identity(&self.settings, self.test_overrides) {
            return Ok(SecretString::new(identity));
        }
        let api_key = firebase_api_key(&self.settings);
        let ctx = RefreshContext {
            file: &self.file,
            api_key: &api_key,
            exchanger: &self.token_exchanger,
            clock: self.clock.as_ref(),
        };
        acquire_id_token(&self.inner, &ctx).await
    }

    pub(crate) fn publish(&self, inner: &AccountInner) {
        let next = compute_state(inner, &self.settings, self.test_overrides);
        let _previous = self.state_tx.send_replace(next);
    }
}
