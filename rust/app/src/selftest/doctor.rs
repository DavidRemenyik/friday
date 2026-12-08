use std::sync::Arc;

use friday_core::account::Account;
use friday_core::provider::Provider;
use friday_core::screen::{LassoState, ScreenService, ScreenTools, decode_rgba};
use friday_core::selftest::SelftestContext;
use friday_platform::OwnWindows;

use crate::platform::Host;

pub(super) fn run(ctx: &SelftestContext) -> bool {
    let host = match Host::connect() {
        Ok(host) => host,
        Err(err) => {
            eprintln!("doctor: platform unavailable: {err}");
            return false;
        }
    };
    let screen = Arc::new(ScreenService::new(
        host.screen_arc(),
        Arc::new(LassoState::default()),
    ));
    let tools = ScreenTools::new(Arc::clone(&screen), host.desktop_arc(), None);

    let list_open = tools.list_open();
    let list_tabs = tools.list_tabs();
    println!("list_open: {list_open}");
    println!("list_tabs: {list_tabs}");
    println!("front: {}", tools.front());

    let displays = match screen.displays() {
        Ok(list) if !list.is_empty() => list,
        Ok(_) => {
            eprintln!("doctor: no displays available");
            return false;
        }
        Err(err) => {
            eprintln!("doctor: display enumeration failed: {err}");
            return false;
        }
    };

    for display in &displays {
        let num = i32::try_from(display.number).unwrap_or(1);
        let _shown = screen.show(num);
        match screen.capture_jpeg(1440, 60, None, OwnWindows::Exclude) {
            Ok(jpeg) => match decode_rgba(&jpeg) {
                Ok((w, h, _)) if w > 0 && h > 0 => {
                    println!(
                        "screen capture of {}: {w}x{h}, {} bytes",
                        display.summary,
                        jpeg.len()
                    );
                }
                Ok((w, h, _)) => {
                    eprintln!("doctor: empty screenshot {w}x{h} on {}", display.summary);
                    return false;
                }
                Err(err) => {
                    eprintln!("doctor: invalid JPEG on {}: {err}", display.summary);
                    return false;
                }
            },
            Err(err) => {
                eprintln!(
                    "doctor: screen capture failed on {}: {err}",
                    display.summary
                );
                return false;
            }
        }
    }
    let _reset = screen.show(0);

    let account = Account::from_home_and_settings(&ctx.home, Arc::clone(&ctx.settings))
        .ok()
        .map(Arc::new);
    match Provider::from_home(&ctx.home, account) {
        Ok(provider) => {
            let readiness = provider.readiness();
            println!(
                "provider: {:?} can_talk={} is_ready={}",
                readiness.backend, readiness.can_talk, readiness.is_ready
            );
        }
        Err(err) => {
            println!("provider: unavailable ({err})");
        }
    }
    true
}
