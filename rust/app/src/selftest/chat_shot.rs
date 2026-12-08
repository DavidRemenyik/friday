use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::Duration;

use friday_core::account::Account;
use friday_core::chat::{ChatRole, ChatStore};
use friday_core::selftest::SelftestContext;
use friday_platform::CaptureRequest;
use tauri::{AppHandle, Manager};

use super::png::{crop_rgba, write_rgba_png};
use super::window;
use crate::app_state::{AppState, AppStateStore, ChatLine};
use crate::bridge::{self, IslandInboundCommand};
use crate::platform::Host;
use crate::{chat_bridge, chat_commands, island};

pub(crate) fn run(ctx: &SelftestContext) -> bool {
    let out_dir = ctx
        .args
        .iter()
        .find(|a| !a.starts_with('-'))
        .map_or_else(|| ctx.home.join("shots"), PathBuf::from);
    let store = ChatStore::open(ctx.home.join("chats"));
    let latest_chat = store.summaries().first().and_then(|s| store.get(&s.id));
    let lines: Vec<ChatLine> = latest_chat
        .as_ref()
        .map(|chat| {
            chat.messages
                .iter()
                .filter(|m| !m.text.is_empty())
                .map(|m| ChatLine {
                    id: m.id.clone(),
                    from_user: m.role == ChatRole::User,
                    text: m.text.clone(),
                })
                .collect()
        })
        .unwrap_or_default();
    if lines.is_empty() {
        eprintln!("chat-shot: no saved chat in FRIDAY_HOME/chats to screenshot");
        return false;
    }

    let passed = Arc::new(AtomicBool::new(false));
    let worker_passed = Arc::clone(&passed);
    let home = ctx.home.clone();
    let settings = Arc::clone(&ctx.settings);

    let builder = tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![
            island::set_interactive,
            chat_commands::chat_turn_start,
            chat_commands::chat_turn_cancel,
            chat_commands::chat_tool_declarations,
            chat_commands::chat_tool_label,
            chat_commands::chat_tool_run,
            chat_commands::chat_context,
            chat_commands::chat_store_load,
            chat_commands::chat_store_write,
            chat_commands::chat_store_delete,
            chat_commands::chat_sync_island,
            chat_commands::chat_learn,
            chat_commands::chat_consolidate,
        ])
        .setup(move |app| {
            let account = Arc::new(
                Account::from_home_and_settings(&home, Arc::clone(&settings))
                    .map_err(std::io::Error::other)?,
            );
            let mut initial = AppState::from_settings(&settings);
            initial.chat.clone_from(&lines);
            chat_bridge::init(app.handle(), &home, &settings, &account)?;
            app.manage(home);
            app.manage(settings);
            app.manage(account);
            app.manage(AppStateStore::new(initial));
            bridge::install_listeners(app.handle());

            let handle = app.handle().clone();
            let flag = Arc::clone(&worker_passed);
            let shot_dir = out_dir.clone();
            thread::spawn(move || {
                let ok = capture_views(&handle, &shot_dir);
                flag.store(ok, Ordering::Release);
                handle.exit(i32::from(!ok));
            });
            Ok(())
        });

    let app = match builder.build(tauri::generate_context!()) {
        Ok(app) => app,
        Err(error) => {
            eprintln!("chat-shot: tauri build failed: {error}");
            return false;
        }
    };
    let _exit = app.run_return(|_, _| {});
    passed.load(Ordering::Acquire)
}

fn capture_views(handle: &AppHandle, out_dir: &Path) -> bool {
    let host = match Host::connect() {
        Ok(h) => h,
        Err(err) => {
            eprintln!("chat-shot: platform unavailable: {err}");
            return false;
        }
    };
    let Ok(displays) = host.screen().displays() else {
        eprintln!("chat-shot: enumerate displays failed");
        return false;
    };
    let Some(primary) = displays.first().cloned() else {
        eprintln!("chat-shot: no display");
        return false;
    };

    let island_win = match window::open_island(handle) {
        Ok(w) => w,
        Err(err) => {
            eprintln!("chat-shot: {err}");
            return false;
        }
    };
    if let Err(err) = window::wait_for_hit_rects(&island_win, Duration::from_secs(20)) {
        eprintln!("chat-shot: {err}");
        return false;
    }
    bridge::emit_current_state(handle);
    bridge::send_island_command(
        handle,
        &IslandInboundCommand::OpenCompose {
            focus: Some(false),
            for_prompt: Some(false),
            prompt_id: None,
            draft: None,
        },
    );
    thread::sleep(Duration::from_millis(1400));

    let drop_frame = match host.screen().capture(CaptureRequest {
        display: Some(primary.id),
        cursor: false,
    }) {
        Ok(f) => f,
        Err(err) => {
            eprintln!("chat-shot: drop capture failed: {err}");
            return false;
        }
    };
    let crop_w = 800u32.min(drop_frame.width);
    let crop_h = 620u32.min(drop_frame.height);
    let crop_x = drop_frame.width.saturating_sub(crop_w) / 2;
    let (cw, ch, cropped) = crop_rgba(
        &drop_frame.rgba,
        drop_frame.width,
        drop_frame.height,
        crop_x,
        0,
        crop_w,
        crop_h,
    );
    if let Err(err) = write_rgba_png(&out_dir.join("drop-chat.png"), cw, ch, &cropped) {
        eprintln!("chat-shot: {err}");
        return false;
    }

    open_chat_on_main(handle);
    thread::sleep(Duration::from_millis(2500));
    window::close(handle, &island_win);
    thread::sleep(Duration::from_millis(500));
    let chat_frame = match host.screen().capture(CaptureRequest {
        display: Some(primary.id),
        cursor: false,
    }) {
        Ok(f) => f,
        Err(err) => {
            eprintln!("chat-shot: chat window capture failed: {err}");
            return false;
        }
    };
    if let Err(err) = write_rgba_png(
        &out_dir.join("chat-window.png"),
        chat_frame.width,
        chat_frame.height,
        &chat_frame.rgba,
    ) {
        eprintln!("chat-shot: {err}");
        return false;
    }
    if let Some(chat_win) = handle.get_webview_window(chat_bridge::CHAT_WINDOW_LABEL) {
        window::close(handle, &chat_win);
    }
    true
}

fn open_chat_on_main(handle: &AppHandle) {
    let app = handle.clone();
    let _scheduled = handle.run_on_main_thread(move || {
        chat_bridge::open_chat_window(&app);
    });
}
