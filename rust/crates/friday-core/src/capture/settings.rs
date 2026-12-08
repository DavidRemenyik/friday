use std::fs;
use std::io::Write as _;
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

use friday_platform::ActivitySource;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::account::permissions;
use crate::home::FridayHome;
use crate::log::Log;

pub const INDEFINITE_PAUSE: f64 = 4_102_444_800.0;

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct CaptureSettings {
    #[serde(default)]
    pub ignored: Vec<String>,
    #[serde(default)]
    pub paused_until: Option<f64>,
}

impl CaptureSettings {
    pub fn load(home: &FridayHome) -> Self {
        let file = home.join("capture.json");
        fs::read(&file)
            .ok()
            .and_then(|bytes| serde_json::from_slice::<Self>(&bytes).ok())
            .unwrap_or_default()
    }

    pub fn save(&self, home: &FridayHome) -> bool {
        let file = home.join("capture.json");
        let Ok(bytes) = serde_json::to_vec(self) else {
            return false;
        };
        let write_res = (|| -> std::io::Result<()> {
            let mut tmp = permissions::create_restricted_temp(home.path())?;
            tmp.write_all(&bytes)?;
            tmp.as_file().sync_all()?;
            tmp.persist(&file).map_err(|err| err.error)?;
            permissions::ensure_owner_only(&file)?;
            Ok(())
        })();
        if let Err(err) = write_res {
            Log::write(&format!("Could not persist capture settings: {err}"));
            return false;
        }
        true
    }

    pub fn paused_at(&self, now: f64) -> bool {
        self.paused_until.is_some_and(|until| until > now)
    }
}

pub fn run_pause_capture(home: &FridayHome, args: &Value) -> Value {
    let minutes = match args.get("minutes") {
        None | Some(Value::Null) => None,
        Some(v) => {
            if v.is_boolean() {
                return json!({ "error": "Use nonnegative whole minutes." });
            }
            let Some(n) = v.as_i64().filter(|&n| n >= 0) else {
                return json!({ "error": "Use nonnegative whole minutes." });
            };
            Some(n)
        }
    };
    let now = now_epoch();
    let mut settings = CaptureSettings::load(home);
    settings.paused_until = Some(match minutes {
        #[expect(
            clippy::cast_precision_loss,
            reason = "pause minutes convert cleanly to seconds"
        )]
        Some(mins) => now + (mins as f64) * 60.0,
        None => INDEFINITE_PAUSE,
    });
    if !settings.save(home) {
        return json!({ "error": "Could not persist capture settings." });
    }
    json!({ "paused": settings.paused_at(now) })
}

pub fn platform_activity_source() -> Option<Arc<dyn ActivitySource>> {
    #[cfg(target_os = "windows")]
    {
        Some(Arc::new(friday_platform_windows::WindowsActivity))
    }
    #[cfg(target_os = "linux")]
    {
        friday_platform_linux::Desktop::detect()
            .ok()
            .map(|desktop| Arc::from(desktop.activity_source()))
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux")))]
    {
        None
    }
}

pub(crate) fn now_epoch() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}
