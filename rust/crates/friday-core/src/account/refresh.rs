use std::path::Path;
use std::sync::{Mutex, PoisonError};
use std::time::SystemTime;

use scopeguard::guard;
use tokio::sync::watch;

use super::auth::{Clock, TOKEN_REFRESH_MARGIN, TokenExchanger, TokenReply};
use super::credentials::{self, Credentials, SecretString};
use super::error::AccountError;
use super::state::AccountInner;

#[derive(Clone)]
pub(crate) struct CachedToken {
    pub(crate) token: SecretString,
    pub(crate) expires: SystemTime,
}

#[derive(Clone)]
pub(crate) enum RefreshOutcome {
    Ok(SecretString),
    Failed,
    Cancelled,
    Io(String),
}

#[derive(Default)]
pub(crate) struct RefreshSlot {
    pub(crate) cached: Option<CachedToken>,
    pub(crate) in_flight: Option<watch::Receiver<Option<RefreshOutcome>>>,
    pub(crate) generation: u64,
}

impl RefreshSlot {
    pub(crate) fn reset(&mut self) {
        self.generation = self.generation.saturating_add(1);
        self.in_flight = None;
        self.cached = None;
    }
}

pub(crate) struct RefreshContext<'a> {
    pub(crate) file: &'a Path,
    pub(crate) api_key: &'a str,
    pub(crate) exchanger: &'a TokenExchanger,
    pub(crate) clock: &'a dyn Clock,
}

enum RefreshRole {
    Cached(SecretString),
    Follower(watch::Receiver<Option<RefreshOutcome>>),
    Leader {
        generation: u64,
        refresh_token: SecretString,
        tx: watch::Sender<Option<RefreshOutcome>>,
    },
}

// Mirrors `Account.idToken()` in `Sources/Friday/Account.swift` L158-177.
pub(crate) async fn acquire_id_token(
    inner: &Mutex<AccountInner>,
    ctx: &RefreshContext<'_>,
) -> Result<SecretString, AccountError> {
    let role = pick_role(inner, ctx.clock.now())?;
    match role {
        RefreshRole::Cached(token) => Ok(token),
        RefreshRole::Follower(mut rx) => {
            let outcome = rx
                .wait_for(Option::is_some)
                .await
                .ok()
                .and_then(|val| val.clone())
                .unwrap_or(RefreshOutcome::Cancelled);
            map_outcome(outcome)
        }
        RefreshRole::Leader {
            generation,
            refresh_token,
            tx,
        } => run_leader(inner, ctx, generation, &refresh_token, tx).await,
    }
}

fn pick_role(inner: &Mutex<AccountInner>, now: SystemTime) -> Result<RefreshRole, AccountError> {
    let mut guard = inner.lock().unwrap_or_else(PoisonError::into_inner);
    if let Some(cached) = &guard.refresh.cached
        && cached.expires > now + TOKEN_REFRESH_MARGIN
    {
        return Ok(RefreshRole::Cached(cached.token.clone()));
    }
    if let Some(rx) = &guard.refresh.in_flight {
        return Ok(RefreshRole::Follower(rx.clone()));
    }
    let Some(token) = guard.refresh_token.clone() else {
        return Err(AccountError::NotSignedIn);
    };
    let generation = guard.refresh.generation;
    let (tx, rx) = watch::channel(None);
    guard.refresh.in_flight = Some(rx);
    Ok(RefreshRole::Leader {
        generation,
        refresh_token: token,
        tx,
    })
}

async fn run_leader(
    inner: &Mutex<AccountInner>,
    ctx: &RefreshContext<'_>,
    generation: u64,
    refresh_token: &SecretString,
    tx: watch::Sender<Option<RefreshOutcome>>,
) -> Result<SecretString, AccountError> {
    let cancel_guard = guard((tx, generation), |(tx, gen_id)| {
        clear_in_flight(inner, gen_id);
        let _sent = tx.send(Some(RefreshOutcome::Cancelled));
    });

    let exchanged = ctx.exchanger.exchange(ctx.api_key, refresh_token).await;
    let (tx, gen_id) = scopeguard::ScopeGuard::into_inner(cancel_guard);

    let outcome = match exchanged {
        Ok(reply) => commit_reply(inner, ctx, gen_id, refresh_token, reply),
        Err(AccountError::MissingFirebaseApiKey) => {
            clear_in_flight(inner, gen_id);
            let _sent = tx.send(Some(RefreshOutcome::Failed));
            return Err(AccountError::MissingFirebaseApiKey);
        }
        Err(_) => {
            clear_in_flight(inner, gen_id);
            RefreshOutcome::Failed
        }
    };
    let _sent = tx.send(Some(outcome.clone()));
    map_outcome(outcome)
}

fn commit_reply(
    inner: &Mutex<AccountInner>,
    ctx: &RefreshContext<'_>,
    generation: u64,
    previous_token: &SecretString,
    reply: TokenReply,
) -> RefreshOutcome {
    let email = {
        let guard = inner.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.refresh.generation != generation {
            return RefreshOutcome::Cancelled;
        }
        guard.email.clone()
    };

    if reply.refresh_token != *previous_token {
        let creds = Credentials {
            refresh_token: reply.refresh_token.clone(),
            email,
        };
        if let Err(err) = credentials::store_credentials(ctx.file, &creds) {
            clear_in_flight(inner, generation);
            return RefreshOutcome::Io(err.to_string());
        }
    }

    let ttl = reply.expires_in_duration();
    let mut guard = inner.lock().unwrap_or_else(PoisonError::into_inner);
    if guard.refresh.generation != generation {
        return RefreshOutcome::Cancelled;
    }
    guard.refresh.in_flight = None;
    if reply.refresh_token != *previous_token {
        guard.refresh_token = Some(reply.refresh_token);
    }
    let expires = ctx.clock.now() + ttl;
    guard.refresh.cached = Some(CachedToken {
        token: reply.id_token.clone(),
        expires,
    });
    RefreshOutcome::Ok(reply.id_token)
}

fn clear_in_flight(inner: &Mutex<AccountInner>, generation: u64) {
    let mut guard = inner.lock().unwrap_or_else(PoisonError::into_inner);
    if guard.refresh.generation == generation {
        guard.refresh.in_flight = None;
    }
}

fn map_outcome(outcome: RefreshOutcome) -> Result<SecretString, AccountError> {
    match outcome {
        RefreshOutcome::Ok(token) => Ok(token),
        RefreshOutcome::Failed => Err(AccountError::RefreshFailed),
        RefreshOutcome::Cancelled => Err(AccountError::Cancelled),
        RefreshOutcome::Io(detail) => Err(AccountError::Transport {
            service: "account storage".to_owned(),
            detail,
        }),
    }
}
