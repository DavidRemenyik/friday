use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::Duration;

use friday_core::account::Account;
use friday_core::onboarding::{JumpStep, OnboardingStage, TutorialStep};
use friday_core::selftest::SelftestContext;
use friday_platform::{CaptureRequest, DisplayId};
use tauri::{AppHandle, Emitter, Manager};

use super::png::write_rgba_png;
use crate::onboarding_bridge;
use crate::onboarding_window;
use crate::platform::Host;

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

    let passed = Arc::new(AtomicBool::new(false));
    let worker_passed = Arc::clone(&passed);
    let home = ctx.home.clone();
    let settings = Arc::clone(&ctx.settings);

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

            let handle = app.handle().clone();
            let flag = Arc::clone(&worker_passed);
            let dir = out_dir.clone();
            thread::spawn(move || {
                let ok = capture_matrix(&handle, &dir);
                flag.store(ok, Ordering::Release);
                handle.exit(i32::from(!ok));
            });
            Ok(())
        });

    let app = match builder.build(tauri::generate_context!()) {
        Ok(app) => app,
        Err(err) => {
            eprintln!("onboarding-shots: tauri build failed: {err}");
            return false;
        }
    };
    let _exit = app.run_return(|_, _| {});
    passed.load(Ordering::Acquire)
}

fn capture_matrix(app: &AppHandle, out_dir: &Path) -> bool {
    let host = match Host::connect() {
        Ok(h) => h,
        Err(err) => {
            eprintln!("onboarding-shots: platform unavailable: {err}");
            return false;
        }
    };
    let Ok(displays) = host.screen().displays() else {
        eprintln!("onboarding-shots: displays failed");
        return false;
    };
    let Some(primary) = displays.first().cloned() else {
        eprintln!("onboarding-shots: no primary display");
        return false;
    };

    if let Err(err) = onboarding_window::open(
        app,
        OnboardingStage::PreSignIn(friday_core::onboarding::PreSignInStep::WhatIsFriday),
        Some(JumpStep::WhatIsFriday),
        true,
        false,
    ) {
        eprintln!("onboarding-shots: open window failed: {err}");
        return false;
    }
    thread::sleep(Duration::from_millis(1200));

    let mut all_ok = true;
    for &step in JumpStep::SCREENSHOT_MATRIX {
        let mut state = onboarding_bridge::onboarding_state(app.state());
        state.clean_capture_mode = true;
        state.show_step_jumper = false;
        state.jump(step);
        onboarding_window::resize_for_stage(app, state.stage, false);
        let _emitted = app.emit("onboarding-state", &state);
        thread::sleep(Duration::from_millis(320));

        let path = out_dir.join(format!("{}.png", step.as_str()));
        if !capture_to(&host, primary.id, &path) {
            all_ok = false;
        }

        if let OnboardingStage::Tutorial(tstep) = state.stage
            && tstep != TutorialStep::Finale
        {
            state.completed_tutorial_steps.insert(tstep);
            if tstep == TutorialStep::MicCheck {
                state.mic_confirmed = true;
            } else if tstep == TutorialStep::SpeakerCheck {
                state.speaker_volume_percent = 50;
                state.speaker_confirmed = true;
            } else if tstep == TutorialStep::VoiceHello {
                "done".clone_into(&mut state.voice_hello_state);
                "Nice to meet you!".clone_into(&mut state.voice_hello_reply);
            }
            let _emitted = app.emit("onboarding-state", &state);
            thread::sleep(Duration::from_millis(260));
            let done_path = out_dir.join(format!("{}-completed.png", step.as_str()));
            if !capture_to(&host, primary.id, &done_path) {
                all_ok = false;
            }
        }
    }
    onboarding_window::close(app);
    all_ok
}

fn capture_to(host: &Host, display_id: DisplayId, path: &Path) -> bool {
    let frame = match host.screen().capture(CaptureRequest {
        display: Some(display_id),
        cursor: false,
    }) {
        Ok(f) => f,
        Err(err) => {
            eprintln!("onboarding-shots: capture {} failed: {err}", path.display());
            return false;
        }
    };
    if let Err(err) = write_rgba_png(path, frame.width, frame.height, &frame.rgba) {
        eprintln!("onboarding-shots: write {} failed: {err}", path.display());
        return false;
    }
    println!("ONBOARDING_SHOT PASS {}", path.display());
    true
}
