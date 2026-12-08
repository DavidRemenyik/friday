use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};
use tokio::task::spawn_blocking;

use crate::account::Account;
use crate::home::FridayHome;
use crate::provider::Provider;
use crate::settings::Settings;

use super::core_services::{CoreHostConfig, CoreHostServices};
use super::selftest_ext_archive::synthetic_jpeg;
use super::selftest_ext_harness::{
    BuiltExtension, build_local_listing, install_local_extension, resolve_extensions_repo,
};
use super::selftest_takeover_mocks::{
    GuiHybridServices, LiveDeskServices, TakeoverMockServices, build_platform_gui_services,
};
use super::services::HostServices;

pub(super) async fn takeover_selftest(
    home: &FridayHome,
    settings: &Arc<Settings>,
    args: &[String],
) -> bool {
    let Some(repo) = resolve_extensions_repo(settings, args) else {
        println!("takeover: FAIL pass -extensionsRepo <path> or set FRIDAY_EXTENSIONS_REPO");
        return false;
    };
    let ext = match build_local_listing(&repo, settings, "computer-use") {
        Ok(ext) => ext,
        Err(err) => {
            println!("takeover: FAIL {err}");
            return false;
        }
    };
    if args.iter().any(|a| a == "--gui") {
        return takeover_gui_check(home, &ext).await;
    }
    if args.iter().any(|a| a == "--live") {
        return takeover_live_check(home, settings, &ext).await;
    }

    let step_num = Arc::new(AtomicUsize::new(0));
    let act_count = Arc::new(AtomicUsize::new(0));
    let services = Arc::new(TakeoverMockServices {
        step: Arc::clone(&step_num),
        acts: Arc::clone(&act_count),
        jpeg: synthetic_jpeg(),
        stop_after_first: Mutex::new(None),
    });
    let Ok(manager) =
        install_local_extension(home, Arc::clone(&services) as Arc<dyn HostServices>, &ext).await
    else {
        println!("takeover: FAIL install computer-use");
        return false;
    };
    let decls = manager.declarations(true);
    let narrated_ok = manager.narrated().contains("computer_use_drive")
        && manager.instruction_block().contains("computer_use_drive")
        && decls
            .iter()
            .any(|d| d.get("name") == Some(&json!("computer_use_drive")));

    let spoken = Arc::new(Mutex::new(Vec::<String>::new()));
    let spoken_cb = Arc::clone(&spoken);
    let m1 = Arc::clone(&manager);
    let driven = spawn_blocking(move || {
        m1.call_tool(
            "computer_use_drive",
            &json!({ "goal": "Follow the Practice desk instructions." }),
            Some(Arc::new(move |line| {
                spoken_cb
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .push(line.to_owned());
            })),
        )
    })
    .await
    .ok()
    .flatten();
    let pass_one = driven.as_ref().is_some_and(|v| {
        v.get("reached") == Some(&json!(true))
            && v.get("actions") == Some(&json!(1))
            && v.get("summary")
                .and_then(Value::as_str)
                .is_some_and(|s| s.contains("FJORD-42"))
    }) && !spoken
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .is_empty();

    step_num.store(0, Ordering::SeqCst);
    act_count.store(0, Ordering::SeqCst);
    *services
        .stop_after_first
        .lock()
        .unwrap_or_else(PoisonError::into_inner) = Some(Arc::clone(&manager));
    let m2 = Arc::clone(&manager);
    let stopped = spawn_blocking(move || {
        m2.call_tool(
            "computer_use_drive",
            &json!({ "goal": "Keep clicking Start." }),
            Some(Arc::new(|_| {})),
        )
    })
    .await
    .ok()
    .flatten();
    *services
        .stop_after_first
        .lock()
        .unwrap_or_else(PoisonError::into_inner) = None;
    let pass_stop = act_count.load(Ordering::SeqCst) == 1
        && stopped
            .as_ref()
            .and_then(|v| v.get("note"))
            .and_then(Value::as_str)
            .is_some_and(|s| s.contains("you started talking"));

    let _uninstalled = manager.uninstall("computer-use");
    println!("takeover: narrated_ok={narrated_ok} pass_one={pass_one} pass_stop={pass_stop}");
    narrated_ok && pass_one && pass_stop && crate::agent::selftest::refusal()
}

async fn takeover_gui_check(home: &FridayHome, ext: &BuiltExtension) -> bool {
    let Some((screen, input)) = build_platform_gui_services() else {
        println!("takeover: FAIL real GUI platform screen/input unavailable on this target");
        return false;
    };
    let core = Arc::new(CoreHostServices::new(CoreHostConfig {
        runtime: tokio::runtime::Handle::current(),
        screen: Some(screen),
        input: Some(input),
        provider: None,
        account: None,
        settings: None,
        on_say: None,
        on_action_status: None,
        on_note: None,
    }));
    let services = Arc::new(GuiHybridServices {
        core,
        step: AtomicUsize::new(0),
        captures: AtomicUsize::new(0),
        acts: AtomicUsize::new(0),
    });
    let Ok(manager) =
        install_local_extension(home, Arc::clone(&services) as Arc<dyn HostServices>, ext).await
    else {
        println!("takeover: FAIL install computer-use for --gui");
        return false;
    };
    let m = Arc::clone(&manager);
    let res = spawn_blocking(move || {
        m.call_tool(
            "computer_use_drive",
            &json!({ "goal": "Move pointer and click center." }),
            Some(Arc::new(|_| {})),
        )
    })
    .await
    .ok()
    .flatten();
    let _uninstalled = manager.uninstall("computer-use");
    let ok = res
        .as_ref()
        .is_some_and(|v| v.get("reached") == Some(&json!(true)))
        && services.captures.load(Ordering::SeqCst) >= 2
        && services.acts.load(Ordering::SeqCst) == 1;
    println!(
        "takeover --gui: ok={ok} captures={} acts={}",
        services.captures.load(Ordering::SeqCst),
        services.acts.load(Ordering::SeqCst)
    );
    ok
}

async fn takeover_live_check(
    home: &FridayHome,
    settings: &Arc<Settings>,
    ext: &BuiltExtension,
) -> bool {
    let Ok(account) = Account::from_home_and_settings(home, Arc::clone(settings)) else {
        println!("takeover --live: FAIL init account");
        return false;
    };
    let Ok(provider) = Provider::from_home(home, Some(Arc::new(account))) else {
        println!("takeover --live: FAIL init provider");
        return false;
    };
    let core = Arc::new(CoreHostServices::new(CoreHostConfig {
        runtime: tokio::runtime::Handle::current(),
        screen: None,
        input: None,
        provider: Some(Arc::new(provider)),
        account: None,
        settings: Some(Arc::clone(settings)),
        on_say: None,
        on_action_status: None,
        on_note: None,
    }));
    let services = Arc::new(LiveDeskServices {
        core,
        jpeg: synthetic_jpeg(),
    });
    let Ok(manager) = install_local_extension(home, services, ext).await else {
        println!("takeover --live: FAIL install");
        return false;
    };
    let m = Arc::clone(&manager);
    let res = spawn_blocking(move || {
        m.call_tool(
            "computer_use_drive",
            &json!({ "goal": "The screen is a blank teal test desk with nothing to click. Immediately call finish with reached true and summary 'Live desk ready'." }),
            Some(Arc::new(|_| {})),
        )
    })
    .await
    .ok()
    .flatten();
    let _uninstalled = manager.uninstall("computer-use");
    println!("takeover --live: reply={res:?}");
    res.as_ref()
        .is_some_and(|v| v.get("ok") == Some(&json!(true)))
}
