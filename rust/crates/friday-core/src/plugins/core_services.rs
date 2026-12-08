use std::fmt;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_platform::{Input, OwnWindows};
use serde_json::Value;
use tokio::runtime::Handle;
use tokio::task::AbortHandle;

use crate::account::Account;
use crate::env::{Env, WORKER_MODEL};
use crate::model::Vertex;
use crate::provider::{OPENAI_DRIVE_MODEL, Provider};
use crate::screen::ScreenService;
use crate::services::gateway_url;
use crate::settings::Settings;
use crate::subagents::{HandOffInput, Subagents};

use super::act_adapter::execute_act;
use super::services::{AccountCredentials, HandoffRequest, HostServices, ProviderInfo};

pub type TextHook = Arc<dyn Fn(&str) + Send + Sync>;

#[derive(Clone)]
pub struct CoreHostConfig {
    pub runtime: Handle,
    pub screen: Option<Arc<ScreenService>>,
    pub input: Option<Arc<dyn Input>>,
    pub provider: Option<Arc<Provider>>,
    pub account: Option<Arc<Account>>,
    pub settings: Option<Arc<Settings>>,
    pub on_say: Option<TextHook>,
    pub on_action_status: Option<TextHook>,
    pub on_note: Option<TextHook>,
}

impl fmt::Debug for CoreHostConfig {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CoreHostConfig")
            .field("has_screen", &self.screen.is_some())
            .field("has_input", &self.input.is_some())
            .field("has_provider", &self.provider.is_some())
            .field("has_account", &self.account.is_some())
            .finish_non_exhaustive()
    }
}

pub struct CoreHostServices {
    cfg: CoreHostConfig,
    in_flight: Mutex<Option<AbortHandle>>,
    subagents: Option<Arc<Subagents>>,
}

impl fmt::Debug for CoreHostServices {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CoreHostServices")
            .field("cfg", &self.cfg)
            .field("has_subagents", &self.subagents.is_some())
            .finish_non_exhaustive()
    }
}

impl CoreHostServices {
    pub fn new(cfg: CoreHostConfig) -> Self {
        Self {
            cfg,
            in_flight: Mutex::new(None),
            subagents: None,
        }
    }

    #[must_use]
    pub fn with_subagents(mut self, subagents: Arc<Subagents>) -> Self {
        self.subagents = Some(subagents);
        self
    }
}

impl HostServices for CoreHostServices {
    fn capture(&self, max_width: f64, quality: f64) -> Result<Vec<u8>, String> {
        let Some(screen) = &self.cfg.screen else {
            return Err("Screen capture service is not available.".to_owned());
        };
        #[expect(
            clippy::cast_possible_truncation,
            clippy::cast_sign_loss,
            reason = "clamped max_width 64.0..=7680.0 fits in u32"
        )]
        let width = max_width.clamp(64.0, 7680.0).round() as u32;
        #[expect(
            clippy::cast_possible_truncation,
            clippy::cast_sign_loss,
            reason = "clamped quality 5.0..=100.0 fits in u8"
        )]
        let q = (quality.clamp(0.05, 1.0) * 100.0).round() as u8;
        screen
            .capture_jpeg(width, q, None, OwnWindows::Exclude)
            .map_err(|err| err.to_string())
    }

    fn settle(&self) -> Result<(), String> {
        let Some(screen) = &self.cfg.screen else {
            return Ok(());
        };
        self.cfg
            .runtime
            .block_on(screen.settle(Duration::from_millis(500)));
        Ok(())
    }

    fn act(&self, name: &str, arguments: &Value) -> Result<Value, String> {
        let Some(input) = &self.cfg.input else {
            return Err("Desktop input service is not available.".to_owned());
        };
        let display = match &self.cfg.screen {
            Some(screen) => screen.shown_display().map_err(|err| err.to_string())?.id,
            None => friday_platform::DisplayId(0),
        };
        execute_act(input.as_ref(), display, name, arguments)
    }

    fn provider_info(&self) -> Result<ProviderInfo, String> {
        let Some(provider) = &self.cfg.provider else {
            return Err("Model provider info service is not available.".to_owned());
        };
        let readiness = provider.readiness();
        Ok(ProviderInfo {
            available: readiness.can_use_computer_use,
            local: readiness.uses_local,
            open_ai: readiness.uses_openai_drive,
        })
    }

    fn generate(&self, body: &Value) -> Result<Value, String> {
        let Some(provider) = &self.cfg.provider else {
            return Err("Model generation service is not available.".to_owned());
        };
        let readiness = provider.readiness();
        let model = if readiness.uses_openai_drive {
            Env::drive_model().unwrap_or_else(|| OPENAI_DRIVE_MODEL.to_owned())
        } else {
            WORKER_MODEL.to_owned()
        };
        let vertex = Vertex::new(Arc::clone(provider));
        let body_owned = body.clone();
        let join = self.cfg.runtime.spawn(async move {
            vertex
                .stream(&model, &body_owned, Duration::from_secs(120), None, |_| {})
                .await
        });
        {
            let mut guard = self
                .in_flight
                .lock()
                .unwrap_or_else(PoisonError::into_inner);
            *guard = Some(join.abort_handle());
        }
        let outcome = self.cfg.runtime.block_on(join);
        {
            let mut guard = self
                .in_flight
                .lock()
                .unwrap_or_else(PoisonError::into_inner);
            *guard = None;
        }
        match outcome {
            Ok(Ok(turn)) => Ok(turn),
            Ok(Err(err)) => Err(err.to_string()),
            Err(join_err) if join_err.is_cancelled() => Err("Cancelled.".to_owned()),
            Err(join_err) => Err(join_err.to_string()),
        }
    }

    fn cancel_generate(&self) {
        let handle = self
            .in_flight
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .take();
        if let Some(abort) = handle {
            abort.abort();
        }
    }

    fn say(&self, text: &str) -> Result<(), String> {
        if let Some(hook) = &self.cfg.on_say {
            hook(text);
        }
        Ok(())
    }

    fn set_action_status(&self, text: &str) -> Result<(), String> {
        if let Some(hook) = &self.cfg.on_action_status {
            hook(text);
        }
        Ok(())
    }

    fn set_provider_endpoint(&self, lease: &str, input: &Value) -> Result<Value, String> {
        let Some(provider) = &self.cfg.provider else {
            return Err("Local provider endpoint service is not available.".to_owned());
        };
        Ok(provider.set_endpoint(input, lease))
    }

    fn clear_provider_endpoint(&self, lease: &str) {
        if let Some(provider) = &self.cfg.provider {
            provider.clear_endpoint(lease);
        }
    }

    fn tasks_op(&self, op: &str, input: &Value) -> Result<Value, String> {
        let Some(subagents) = &self.subagents else {
            return Err("Tasks service is not available.".to_owned());
        };
        let mut req = input.clone();
        if let Value::Object(ref mut map) = req {
            map.insert("op".to_owned(), Value::String(op.to_owned()));
        }
        let sa = Arc::clone(subagents);
        Ok(self
            .cfg
            .runtime
            .block_on(async move { sa.serve(&req).await }))
    }

    fn handoff(&self, request: HandoffRequest) -> Result<Value, String> {
        let Some(subagents) = &self.subagents else {
            return Err("Hand-off service is not available.".to_owned());
        };
        let sa = Arc::clone(subagents);
        let input = HandOffInput {
            goal: request.goal,
            folder: request.folder,
            agent: request.agent,
            runner: Some(request.runner),
            ..HandOffInput::default()
        };
        Ok(self
            .cfg
            .runtime
            .block_on(async move { sa.hand_off(input).await }))
    }

    fn account(&self) -> Result<AccountCredentials, String> {
        let (Some(account), Some(settings)) = (&self.cfg.account, &self.cfg.settings) else {
            return Err("Account service is not available.".to_owned());
        };
        let gateway =
            gateway_url(settings).ok_or_else(|| "Sign in to Friday Cloud first.".to_owned())?;
        let token = self
            .cfg
            .runtime
            .block_on(account.id_token())
            .map_err(|_| "Sign in to Friday Cloud first.".to_owned())?;
        Ok(AccountCredentials {
            gateway: gateway.to_string(),
            token: token.expose().to_owned(),
        })
    }

    fn deliver_note(&self, note: &str) {
        if let Some(hook) = &self.cfg.on_note {
            hook(note);
        }
    }
}
