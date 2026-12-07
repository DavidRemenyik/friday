use std::collections::BTreeMap;
use std::path::Path;

use friday_setup::config::WORKER_MODEL;

use crate::account::{Account, AccountState, SecretString};

use super::omo_auth;
use super::store::{ProviderInner, build_snapshot, effective_gemini_key, effective_text_key};
use super::types::{Backend, ProviderReadiness, ProviderSnapshot, realtime_model_name};
use super::url_policy::{is_loopback, normalized_chat_url, resolve_model};

pub(crate) fn compute_readiness(
    guard: &ProviderInner,
    env: &BTreeMap<String, String>,
    user_home: &Path,
    omo_google_key: &SecretString,
    account: Option<&Account>,
) -> ProviderReadiness {
    let uses_local = guard.endpoint.is_some();
    let backend = guard.settings.backend;
    let uses_cloud = !uses_local && backend == Backend::Cloud;
    let gemini_key = effective_gemini_key(&guard.settings, env, omo_google_key);
    let text_key = effective_text_key(&guard.settings, env);
    let uses_own_key_ready = match backend {
        Backend::Cloud => false,
        Backend::Gemini => !gemini_key.is_empty(),
        Backend::OmoChatGPT => omo_auth::chatgpt(user_home).is_some(),
        Backend::OmoClaude => omo_auth::claude_config(user_home).is_some(),
        Backend::OpenAI | Backend::OpenRouter | Backend::Anthropic => !text_key.is_empty(),
        Backend::Custom => normalized_chat_url(&guard.settings.base_url).is_some_and(|url| {
            !guard.settings.chat_model.trim().is_empty()
                && (is_loopback(&url) || !text_key.is_empty())
        }),
    };
    let acc_state = account.map(Account::state);
    let cloud_ready = acc_state.as_ref().is_some_and(AccountState::cloud_ready);
    let uses_openai_voice =
        !uses_local && backend == Backend::OpenAI && !text_key.is_empty() && gemini_key.is_empty();
    let uses_speech_session = uses_local
        || (gemini_key.is_empty()
            && (backend.uses_omo_sign_in()
                || matches!(
                    backend,
                    Backend::Custom | Backend::OpenRouter | Backend::Anthropic
                )));
    let is_ready = if uses_local {
        true
    } else if uses_cloud {
        cloud_ready
    } else {
        uses_own_key_ready
    };
    let can_talk = if uses_local {
        true
    } else if uses_cloud {
        cloud_ready
    } else if uses_openai_voice {
        true
    } else if uses_speech_session {
        uses_own_key_ready
    } else {
        !gemini_key.is_empty()
    };
    let uses_openai_drive = uses_openai_voice;
    let can_use_computer_use = !uses_local
        && if uses_cloud {
            is_ready
        } else {
            uses_openai_drive || !gemini_key.is_empty()
        };

    let status_title = compute_status_title(uses_local, backend, acc_state.as_ref());
    let snap = build_snapshot(guard, env, omo_google_key);
    let status_subtitle = compute_status_subtitle(
        guard,
        &snap,
        acc_state.as_ref(),
        uses_own_key_ready,
        uses_openai_voice,
        uses_speech_session,
    );

    ProviderReadiness {
        backend,
        uses_local,
        uses_cloud,
        uses_own_key_ready,
        is_ready,
        can_talk,
        uses_openai_voice,
        uses_speech_session,
        can_use_computer_use,
        uses_openai_drive,
        status_title,
        status_subtitle,
    }
}

fn compute_status_title(
    uses_local: bool,
    backend: Backend,
    acc_state: Option<&AccountState>,
) -> String {
    if uses_local {
        return "Local (Incognito)".to_owned();
    }
    if backend == Backend::Cloud {
        return match acc_state {
            Some(s) if s.signed_in() => {
                if s.using_custom_gateway() {
                    "Custom Gateway".to_owned()
                } else {
                    "Friday Account".to_owned()
                }
            }
            _ => "Not Signed In".to_owned(),
        };
    }
    backend.title().to_owned()
}

fn compute_status_subtitle(
    guard: &ProviderInner,
    snap: &ProviderSnapshot,
    acc_state: Option<&AccountState>,
    uses_own_key_ready: bool,
    uses_openai_voice: bool,
    uses_speech_session: bool,
) -> String {
    if let Some(ep) = &guard.endpoint {
        return format!("{} at {}", ep.model, ep.url);
    }
    let backend = guard.settings.backend;
    match backend {
        Backend::Cloud => match acc_state {
            Some(s) if s.signed_in() && s.waitlisted() => {
                "On the Friday Cloud waitlist \u{2014} or add your own API key in Account."
                    .to_owned()
            }
            Some(s) if s.signed_in() => s
                .email
                .clone()
                .unwrap_or_else(|| "Signed in to Friday Cloud".to_owned()),
            _ => "Sign in to Friday Cloud or add your own API key.".to_owned(),
        },
        Backend::Gemini => {
            if uses_own_key_ready {
                "Using your Gemini API key directly".to_owned()
            } else {
                "Add your Gemini API key in Account.".to_owned()
            }
        }
        Backend::OpenAI
        | Backend::OpenRouter
        | Backend::Anthropic
        | Backend::Custom
        | Backend::OmoChatGPT
        | Backend::OmoClaude => {
            if uses_own_key_ready {
                let model = resolve_model(WORKER_MODEL, snap);
                if uses_openai_voice {
                    format!(
                        "{model} \u{00b7} Voice via {}",
                        realtime_model_name(&guard.settings.live_model)
                    )
                } else if uses_speech_session {
                    format!("{model} \u{00b7} On-device speech")
                } else {
                    format!("{model} \u{00b7} Voice via Gemini key")
                }
            } else if backend.uses_omo_sign_in() {
                format!("Sign in with omo to use {}.", backend.title())
            } else {
                format!("Finish {} setup in Account.", backend.title())
            }
        }
    }
}
