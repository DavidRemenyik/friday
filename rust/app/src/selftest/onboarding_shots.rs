use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, PoisonError, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use friday_core::account::Account;
use friday_core::onboarding::{JumpStep, OnboardingStage, OnboardingState, PreSignInStep};
use friday_core::selftest::SelftestContext;
use friday_platform::{CaptureRequest, DisplayId};
use serde::Deserialize;
use tauri::{AppHandle, Emitter, Listener, Manager, RunEvent, WebviewWindow};

use super::onboarding_seed::{base_state_for_step, mark_tutorial_completed};
#[cfg(not(target_os = "linux"))]
use super::png::crop_rgba;
use super::png::{fnv1a_rgba, write_rgba_png};
use super::window;
use crate::onboarding_bridge::{self, OnboardingBridge};
use crate::onboarding_window;
use crate::platform::Host;

#[derive(Debug, Deserialize)]
struct ReadyEvent {
    step: String,
    completed: bool,
}

struct ShotContext<'a> {
    host: &'a Host,
    display_id: DisplayId,
    #[cfg(not(target_os = "linux"))]
    app: &'a AppHandle,
    #[cfg(not(target_os = "linux"))]
    win: &'a WebviewWindow,
    out_dir: &'a Path,
    seen_hashes: HashMap<u64, String>,
}

impl ShotContext<'_> {
    fn capture(&mut self, label: &str) -> Result<(), String> {
        let deadline = Instant::now() + Duration::from_secs(2);
        loop {
            let (w, h, rgba) = self.grab_frame(label)?;
            let hash = fnv1a_rgba(w, h, &rgba);
            if let Some(prev) = self.seen_hashes.get(&hash) {
                if Instant::now() < deadline {
                    continue;
                }
                return Err(format!(
                    "stale or identical frame: '{label}' matched '{prev}' (hash {hash:016x})"
                ));
            }
            self.seen_hashes.insert(hash, label.to_owned());
            let path = self.out_dir.join(format!("{label}.png"));
            write_rgba_png(&path, w, h, &rgba)?;
            println!("ONBOARDING_SHOT PASS {}", path.display());
            return Ok(());
        }
    }

    fn grab_frame(&self, label: &str) -> Result<(u32, u32, Vec<u8>), String> {
        let req = CaptureRequest {
            display: Some(self.display_id),
            cursor: false,
        };
        let frame = self
            .host
            .screen()
            .capture(req)
            .map_err(|err| format!("capture {label} failed: {err}"))?;
        #[cfg(target_os = "linux")]
        return Ok((frame.width, frame.height, frame.rgba));
        #[cfg(not(target_os = "linux"))]
        {
            let m = window::read_metrics(self.app, self.win)?;
            let x = u32::try_from(m.origin.x.max(0)).unwrap_or(0);
            let y = u32::try_from(m.origin.y.max(0)).unwrap_or(0);
            Ok(crop_rgba(
                &frame.rgba,
                frame.width,
                frame.height,
                x,
                y,
                m.size.width.min(frame.width),
                m.size.height.min(frame.height),
            ))
        }
    }
}

pub(crate) fn run(ctx: &SelftestContext) -> bool {
    let out_dir = ctx
        .args
        .iter()
        .find(|a| !a.starts_with('-'))
        .map_or_else(|| ctx.home.join("onboarding-shots"), PathBuf::from);
    if let Err(err) = std::fs::create_dir_all(&out_dir) {
        eprintln!("onboarding-shots: create_dir_all failed: {err}");
        return false;
    }

    let (passed, started) = (Arc::new(AtomicBool::new(false)), AtomicBool::new(false));
    let worker_passed = Arc::clone(&passed);
    let (home, settings) = (ctx.home.clone(), Arc::clone(&ctx.settings));
    let builder = tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![
            onboarding_bridge::onboarding_state,
            onboarding_bridge::onboarding_action,
            onboarding_bridge::onboarding_voice_preview,
        ])
        .setup(move |app| {
            let account = Arc::new(
                Account::from_home_and_settings(&home, Arc::clone(&settings))
                    .map_err(std::io::Error::other)?,
            );
            onboarding_bridge::init(app.handle(), &home, &settings, &account);
            app.manage(home);
            app.manage(settings);
            app.manage(account);
            Ok(())
        });

    let Ok(app) = builder.build(tauri::generate_context!()) else {
        eprintln!("onboarding-shots: tauri build failed");
        return false;
    };
    let _exit = app.run_return(move |handle, event| {
        if !matches!(event, RunEvent::Ready) || started.swap(true, Ordering::AcqRel) {
            return;
        }
        let (h, flag, dir) = (handle.clone(), Arc::clone(&worker_passed), out_dir.clone());
        thread::spawn(move || {
            let res = capture_matrix(&h, &dir);
            if let Err(ref err) = res {
                eprintln!("onboarding-shots: {err}");
            }
            flag.store(res.is_ok(), Ordering::Release);
            h.exit(i32::from(res.is_err()));
        });
    });
    passed.load(Ordering::Acquire)
}

fn capture_matrix(app: &AppHandle, out_dir: &Path) -> Result<(), String> {
    let host = Host::connect().map_err(|e| format!("platform unavailable: {e}"))?;
    let Some(primary) = host
        .screen()
        .displays()
        .map_err(|e| format!("displays failed: {e}"))?
        .into_iter()
        .next()
    else {
        return Err("no primary display".to_owned());
    };

    let (ready_tx, ready_rx) = mpsc::channel::<ReadyEvent>();
    let listener_id = app.listen("onboarding-ready", move |event| {
        if let Ok(parsed) = serde_json::from_str::<ReadyEvent>(event.payload()) {
            let _sent = ready_tx.send(parsed);
        }
    });

    set_bridge_state(app, &base_state_for_step(JumpStep::WhatIsFriday))?;
    let win = onboarding_window::open(
        app,
        OnboardingStage::PreSignIn(PreSignInStep::WhatIsFriday),
        Some(JumpStep::WhatIsFriday),
        true,
        false,
    )
    .inspect_err(|_| app.unlisten(listener_id))?;

    let mut shots = ShotContext {
        host: &host,
        display_id: primary.id,
        #[cfg(not(target_os = "linux"))]
        app,
        #[cfg(not(target_os = "linux"))]
        win: &win,
        out_dir,
        seen_hashes: HashMap::new(),
    };
    let result = JumpStep::SCREENSHOT_MATRIX
        .iter()
        .enumerate()
        .try_for_each(|(idx, &step)| capture_step(app, &win, &ready_rx, &mut shots, idx, step));

    app.unlisten(listener_id);
    window::close(app, &win);
    result
}

fn capture_step(
    app: &AppHandle,
    win: &WebviewWindow,
    ready_rx: &mpsc::Receiver<ReadyEvent>,
    shots: &mut ShotContext<'_>,
    idx: usize,
    step: JumpStep,
) -> Result<(), String> {
    let mut state = base_state_for_step(step);
    if idx > 0 {
        push_state(app, win, &state, true)?;
    }
    let timeout = Duration::from_secs(if idx == 0 { 20 } else { 15 });
    wait_for_ready(ready_rx, step.as_str(), false, timeout)?;
    shots.capture(step.as_str())?;

    if let Some(tstep) = step.as_tutorial() {
        mark_tutorial_completed(&mut state, tstep);
        push_state(app, win, &state, false)?;
        wait_for_ready(ready_rx, step.as_str(), true, Duration::from_secs(15))?;
        shots.capture(&format!("{}-completed", step.as_str()))?;
    }
    Ok(())
}

fn set_bridge_state(app: &AppHandle, next: &OnboardingState) -> Result<(), String> {
    let bridge = app
        .try_state::<OnboardingBridge>()
        .ok_or_else(|| "onboarding bridge unavailable".to_owned())?;
    *bridge.state.lock().unwrap_or_else(PoisonError::into_inner) = next.clone();
    Ok(())
}

fn push_state(
    app: &AppHandle,
    win: &WebviewWindow,
    state: &OnboardingState,
    resize: bool,
) -> Result<(), String> {
    set_bridge_state(app, state)?;
    if resize {
        onboarding_window::resize_for_stage_sync(app, win, state.stage, false)?;
    }
    win.emit("onboarding-state", state)
        .map_err(|err| format!("emit onboarding-state: {err}"))
}

fn wait_for_ready(
    rx: &mpsc::Receiver<ReadyEvent>,
    expected_step: &str,
    expected_completed: bool,
    timeout: Duration,
) -> Result<(), String> {
    let deadline = Instant::now() + timeout;
    while let Some(rem) = deadline.checked_duration_since(Instant::now()) {
        match rx.recv_timeout(rem) {
            Ok(ev) if ev.step == expected_step && ev.completed == expected_completed => {
                return Ok(());
            }
            Ok(_) => {}
            Err(_) => break,
        }
    }
    Err(format!(
        "timed out waiting for onboarding-ready step={expected_step} completed={expected_completed}"
    ))
}
