use std::sync::Arc;
use url::Url;

use crate::services::{context_url, gateway_url};
use crate::settings::Settings;

use super::credentials::SecretString;

pub const USAGE_SPENT: &str = "You've used today's Friday Cloud usage. It resets at midnight UTC.";

pub trait BrowserOpener: Send + Sync {
    fn open_url(&self, url: &Url) -> Result<(), String>;
}

pub trait AccountChangeHook: Send + Sync {
    fn account_changed(&self);
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SentInvite {
    pub email: String,
    pub joined: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AccessStatus {
    Approved,
    Waitlist,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Readiness {
    GatewayNotConfigured,
    SignedOut,
    Waitlisted,
    Ready,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GatewayMode {
    FridayCloudSealed,
    CustomGatewayUnsealed,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvitesState {
    pub left: Option<u64>,
    pub sent: Vec<SentInvite>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AccountState {
    pub readiness: Readiness,
    pub gateway_mode: GatewayMode,
    pub has_credentials: bool,
    pub email: Option<String>,
    pub invites: Option<InvitesState>,
}

impl AccountState {
    pub const fn signed_in(&self) -> bool {
        matches!(self.readiness, Readiness::Ready | Readiness::Waitlisted)
    }

    pub const fn cloud_ready(&self) -> bool {
        matches!(self.readiness, Readiness::Ready)
    }

    pub const fn waitlisted(&self) -> bool {
        matches!(self.readiness, Readiness::Waitlisted)
    }

    pub const fn gateway_configured(&self) -> bool {
        !matches!(self.readiness, Readiness::GatewayNotConfigured)
    }

    pub const fn using_custom_gateway(&self) -> bool {
        matches!(self.gateway_mode, GatewayMode::CustomGatewayUnsealed)
    }

    pub const fn is_sealed_gateway(&self) -> bool {
        matches!(self.gateway_mode, GatewayMode::FridayCloudSealed)
    }

    // Mirrors `Account.usageText` in `Sources/Friday/Account.swift` L21-26.
    pub const fn usage_text(&self) -> &'static str {
        match self.readiness {
            Readiness::GatewayNotConfigured => "Friday gateway is not configured.",
            Readiness::SignedOut => "Sign in to use Friday Cloud.",
            Readiness::Waitlisted => {
                "You’re on the Friday Cloud list. We’ll email you when you’re in."
            }
            Readiness::Ready => "Friday Cloud · Daily usage resets at midnight UTC.",
        }
    }
}

#[derive(Debug, Clone)]
pub struct LiveRequest {
    pub url: Url,
    pub authorization: SecretString,
}

pub(crate) struct AccountInner {
    pub(crate) refresh_token: Option<SecretString>,
    pub(crate) email: Option<String>,
    pub(crate) waitlisted: bool,
    pub(crate) invites: Option<InvitesState>,
    pub(crate) pending_state: Option<super::auth::PendingState>,
    pub(crate) refresh: super::refresh::RefreshSlot,
}

// Mirrors `Account.testIdentity` in `Sources/Friday/Account.swift` L39-43.
pub(crate) fn test_identity(settings: &Settings, test_overrides: bool) -> Option<String> {
    if !test_overrides {
        return None;
    }
    let ctx = context_url(settings)?;
    if ctx.scheme() != "http" {
        return None;
    }
    settings
        .raw_string("contextTestIdentity")
        .filter(|id| id.starts_with("test:"))
}

pub(crate) fn compute_state(
    inner: &AccountInner,
    settings: &Arc<Settings>,
    test_overrides: bool,
) -> AccountState {
    let has_credentials =
        inner.refresh_token.is_some() || test_identity(settings, test_overrides).is_some();
    let readiness = if gateway_url(settings).is_none() {
        Readiness::GatewayNotConfigured
    } else if !has_credentials {
        Readiness::SignedOut
    } else if inner.waitlisted {
        Readiness::Waitlisted
    } else {
        Readiness::Ready
    };
    let gateway_mode = if settings.using_custom_gateway() {
        GatewayMode::CustomGatewayUnsealed
    } else {
        GatewayMode::FridayCloudSealed
    };
    AccountState {
        readiness,
        gateway_mode,
        has_credentials,
        email: inner.email.clone(),
        invites: inner.invites.clone(),
    }
}
