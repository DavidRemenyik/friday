use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use friday_setup::config::LIVE_MODEL;

use crate::account::{Account, SecretString, permissions};
use crate::log::Log;

use super::types::{
    Backend, DEFAULT_ANTHROPIC_BASE, DEFAULT_GEMINI_BASE, DEFAULT_GEMINI_LIVE_BASE,
    DEFAULT_OPENAI_BASE, DEFAULT_OPENROUTER_BASE, Endpoint, ProviderSettings, ProviderSnapshot,
};

#[derive(Clone)]
pub struct ProviderConfig {
    pub file: PathBuf,
    pub env: BTreeMap<String, String>,
    pub user_home: PathBuf,
    pub cwd: PathBuf,
    pub omo_google_key: Option<SecretString>,
    pub account: Option<Arc<Account>>,
}

impl fmt::Debug for ProviderConfig {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ProviderConfig")
            .field("file", &self.file)
            .field("user_home", &self.user_home)
            .field("cwd", &self.cwd)
            .field("has_omo_google_key", &self.omo_google_key.is_some())
            .field("has_account", &self.account.is_some())
            .finish_non_exhaustive()
    }
}

pub(crate) struct ProviderInner {
    pub(crate) settings: ProviderSettings,
    pub(crate) endpoint: Option<Endpoint>,
    pub(crate) gemini_base: String,
    pub(crate) gemini_live_base: String,
    pub(crate) openai_base: String,
    pub(crate) openrouter_base: String,
    pub(crate) anthropic_base: String,
}

impl ProviderInner {
    pub(crate) fn new(settings: ProviderSettings) -> Self {
        Self {
            settings,
            endpoint: None,
            gemini_base: DEFAULT_GEMINI_BASE.to_owned(),
            gemini_live_base: DEFAULT_GEMINI_LIVE_BASE.to_owned(),
            openai_base: DEFAULT_OPENAI_BASE.to_owned(),
            openrouter_base: DEFAULT_OPENROUTER_BASE.to_owned(),
            anthropic_base: DEFAULT_ANTHROPIC_BASE.to_owned(),
        }
    }
}

pub(crate) fn load_settings(path: &Path) -> Option<ProviderSettings> {
    let bytes = fs::read(path).ok()?;
    serde_json::from_slice::<ProviderSettings>(&bytes).ok()
}

pub(crate) fn save_settings(path: &Path, settings: &ProviderSettings) {
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    if let Err(err) = fs::create_dir_all(parent) {
        Log::write(&format!("provider: save failed: {err}"));
        return;
    }
    let Ok(bytes) = serde_json::to_vec(settings) else {
        Log::write("provider: save failed: serialization error");
        return;
    };
    let mut tmp = match permissions::create_restricted_temp(parent) {
        Ok(t) => t,
        Err(err) => {
            Log::write(&format!("provider: could not write provider.json: {err}"));
            return;
        }
    };
    if tmp.write_all(&bytes).is_err()
        || tmp.as_file().sync_all().is_err()
        || tmp.persist(path).is_err()
        || permissions::ensure_owner_only(path).is_err()
    {
        Log::write("provider: could not write provider.json");
    }
}

pub(crate) fn default_from_env(
    env: &BTreeMap<String, String>,
    omo_google_key: Option<&SecretString>,
    signed_in: bool,
) -> ProviderSettings {
    if signed_in {
        return ProviderSettings::default();
    }
    if omo_google_key.is_some_and(|k| !k.is_empty()) {
        return ProviderSettings {
            backend: Backend::Gemini,
            ..ProviderSettings::default()
        };
    }
    let candidates = [
        ("GEMINI_API_KEY", Backend::Gemini),
        ("OPENROUTER_API_KEY", Backend::OpenRouter),
        ("OPENAI_API_KEY", Backend::OpenAI),
        ("ANTHROPIC_API_KEY", Backend::Anthropic),
    ];
    for (env_key, backend) in candidates {
        if env.get(env_key).is_some_and(|v| !v.trim().is_empty()) {
            return ProviderSettings {
                backend,
                ..ProviderSettings::default()
            };
        }
    }
    ProviderSettings::default()
}

pub(crate) fn effective_gemini_key(
    settings: &ProviderSettings,
    env: &BTreeMap<String, String>,
    omo_google_key: &SecretString,
) -> SecretString {
    let saved = settings.gemini_key.expose().trim();
    if !saved.is_empty() {
        return SecretString::new(saved);
    }
    if let Some(from_env) = env
        .get("GEMINI_API_KEY")
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
    {
        return SecretString::new(from_env);
    }
    omo_google_key.clone()
}

pub(crate) fn effective_text_key(
    settings: &ProviderSettings,
    env: &BTreeMap<String, String>,
) -> SecretString {
    if settings.backend.uses_omo_sign_in() {
        return SecretString::new("");
    }
    let saved = settings.text_key.expose().trim();
    if !saved.is_empty() {
        return SecretString::new(saved);
    }
    let env_key = match settings.backend {
        Backend::OpenAI | Backend::Custom => "OPENAI_API_KEY",
        Backend::OpenRouter => "OPENROUTER_API_KEY",
        Backend::Anthropic => "ANTHROPIC_API_KEY",
        Backend::Cloud | Backend::Gemini | Backend::OmoChatGPT | Backend::OmoClaude => {
            return SecretString::new("");
        }
    };
    env.get(env_key)
        .map_or_else(|| SecretString::new(""), |s| SecretString::new(s.trim()))
}

pub(crate) fn build_snapshot(
    guard: &ProviderInner,
    env: &BTreeMap<String, String>,
    omo_google_key: &SecretString,
) -> ProviderSnapshot {
    let uses_local = guard.endpoint.is_some();
    let live_custom = guard.settings.live_model.trim();
    let live_model = if live_custom.is_empty() {
        LIVE_MODEL.to_owned()
    } else {
        live_custom.to_owned()
    };
    ProviderSnapshot {
        backend: if uses_local {
            Backend::Custom
        } else {
            guard.settings.backend
        },
        gemini_key: if uses_local {
            SecretString::new("")
        } else {
            effective_gemini_key(&guard.settings, env, omo_google_key)
        },
        text_key: if uses_local {
            SecretString::new("")
        } else {
            effective_text_key(&guard.settings, env)
        },
        base_url: guard.endpoint.as_ref().map_or_else(
            || guard.settings.base_url.trim().to_owned(),
            |ep| ep.url.as_str().to_owned(),
        ),
        chat_model: guard.endpoint.as_ref().map_or_else(
            || guard.settings.chat_model.trim().to_owned(),
            |ep| ep.model.clone(),
        ),
        fast_model: guard.endpoint.as_ref().map_or_else(
            || guard.settings.fast_model.trim().to_owned(),
            |ep| ep.model.clone(),
        ),
        live_model,
        gemini_base: guard.gemini_base.clone(),
        gemini_live_base: guard.gemini_live_base.clone(),
        openai_base: guard.openai_base.clone(),
        openrouter_base: guard.openrouter_base.clone(),
        anthropic_base: guard.anthropic_base.clone(),
        endpoint: guard.endpoint.clone(),
    }
}
