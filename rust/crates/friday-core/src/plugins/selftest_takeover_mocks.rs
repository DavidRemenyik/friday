use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};

#[cfg(not(any(target_os = "linux", target_os = "windows")))]
use crate::screen::ScreenService;
#[cfg(any(target_os = "linux", target_os = "windows"))]
use crate::screen::{LassoState, ScreenService};

use super::core_services::CoreHostServices;
use super::manager::PluginManager;
use super::services::{HostServices, ProviderInfo};

#[cfg(target_os = "linux")]
pub(super) fn build_platform_gui_services()
-> Option<(Arc<ScreenService>, Arc<dyn friday_platform::Input>)> {
    let desktop = friday_platform_linux::Desktop::detect().ok()?;
    let screen = Arc::new(ScreenService::new(
        Arc::from(desktop.screen()),
        Arc::new(LassoState::default()),
    ));
    let input: Arc<dyn friday_platform::Input> = Arc::from(desktop.input());
    Some((screen, input))
}

#[cfg(target_os = "windows")]
#[expect(
    clippy::unnecessary_wraps,
    reason = "same signature as the Linux and macOS versions, which can return None"
)]
pub(super) fn build_platform_gui_services()
-> Option<(Arc<ScreenService>, Arc<dyn friday_platform::Input>)> {
    let screen = Arc::new(ScreenService::new(
        Arc::new(friday_platform_windows::WindowsScreen),
        Arc::new(LassoState::default()),
    ));
    let input: Arc<dyn friday_platform::Input> = Arc::new(friday_platform_windows::WindowsInput);
    Some((screen, input))
}

#[cfg(not(any(target_os = "linux", target_os = "windows")))]
pub(super) fn build_platform_gui_services()
-> Option<(Arc<ScreenService>, Arc<dyn friday_platform::Input>)> {
    None
}

pub(super) struct TakeoverMockServices {
    pub step: Arc<AtomicUsize>,
    pub acts: Arc<AtomicUsize>,
    pub jpeg: Vec<u8>,
    pub stop_after_first: Mutex<Option<Arc<PluginManager>>>,
}

impl HostServices for TakeoverMockServices {
    fn capture(&self, _max_width: f64, _quality: f64) -> Result<Vec<u8>, String> {
        Ok(self.jpeg.clone())
    }
    fn settle(&self) -> Result<(), String> {
        Ok(())
    }
    fn act(&self, _name: &str, _arguments: &Value) -> Result<Value, String> {
        let count = self.acts.fetch_add(1, Ordering::SeqCst) + 1;
        if count == 1
            && let Some(mgr) = self
                .stop_after_first
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .clone()
        {
            mgr.stop("you started talking");
        }
        Ok(json!({ "ok": true }))
    }
    fn provider_info(&self) -> Result<ProviderInfo, String> {
        Ok(ProviderInfo {
            available: true,
            local: false,
            open_ai: false,
        })
    }
    fn generate(&self, _body: &Value) -> Result<Value, String> {
        let idx = self.step.fetch_add(1, Ordering::SeqCst);
        Ok(match idx {
            0 => json!({ "role": "model", "parts": [
                { "text": "Zooming in on the Practice desk." },
                { "functionCall": { "name": "zoom", "args": { "x1": 100, "y1": 100, "x2": 500, "y2": 500 } } }
            ] }),
            1 => json!({ "role": "model", "parts": [
                { "text": "Clicking the Done button." },
                { "functionCall": { "name": "click", "args": { "x": 300, "y": 300, "intent": "Click Done" } } }
            ] }),
            _ => json!({ "role": "model", "parts": [
                { "functionCall": { "name": "finish", "args": { "summary": "Completed desk; secret is FJORD-42.", "reached": true } } }
            ] }),
        })
    }
    fn set_action_status(&self, _text: &str) -> Result<(), String> {
        Ok(())
    }
}

pub(super) struct GuiHybridServices {
    pub core: Arc<CoreHostServices>,
    pub step: AtomicUsize,
    pub captures: AtomicUsize,
    pub acts: AtomicUsize,
}

impl HostServices for GuiHybridServices {
    fn capture(&self, max_width: f64, quality: f64) -> Result<Vec<u8>, String> {
        let bytes = self.core.capture(max_width, quality)?;
        self.captures.fetch_add(1, Ordering::SeqCst);
        Ok(bytes)
    }
    fn settle(&self) -> Result<(), String> {
        self.core.settle()
    }
    fn act(&self, name: &str, arguments: &Value) -> Result<Value, String> {
        let res = self.core.act(name, arguments)?;
        self.acts.fetch_add(1, Ordering::SeqCst);
        Ok(res)
    }
    fn provider_info(&self) -> Result<ProviderInfo, String> {
        Ok(ProviderInfo {
            available: true,
            local: false,
            open_ai: false,
        })
    }
    fn generate(&self, _body: &Value) -> Result<Value, String> {
        let idx = self.step.fetch_add(1, Ordering::SeqCst);
        Ok(if idx == 0 {
            json!({ "role": "model", "parts": [
                { "text": "Clicking center of screen." },
                { "functionCall": { "name": "click", "args": { "x": 500, "y": 500, "intent": "Click center" } } }
            ] })
        } else {
            json!({ "role": "model", "parts": [
                { "functionCall": { "name": "finish", "args": { "summary": "Clicked center on real display.", "reached": true } } }
            ] })
        })
    }
    fn set_action_status(&self, _text: &str) -> Result<(), String> {
        Ok(())
    }
}

pub(super) struct LiveDeskServices {
    pub core: Arc<CoreHostServices>,
    pub jpeg: Vec<u8>,
}

impl HostServices for LiveDeskServices {
    fn capture(&self, _max_width: f64, _quality: f64) -> Result<Vec<u8>, String> {
        Ok(self.jpeg.clone())
    }
    fn settle(&self) -> Result<(), String> {
        Ok(())
    }
    fn act(&self, _name: &str, _arguments: &Value) -> Result<Value, String> {
        Ok(json!({ "ok": true }))
    }
    fn provider_info(&self) -> Result<ProviderInfo, String> {
        self.core.provider_info()
    }
    fn generate(&self, body: &Value) -> Result<Value, String> {
        self.core.generate(body)
    }
    fn cancel_generate(&self) {
        self.core.cancel_generate();
    }
    fn set_action_status(&self, _text: &str) -> Result<(), String> {
        Ok(())
    }
}
