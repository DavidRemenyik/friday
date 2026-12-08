#[cfg(not(any(target_os = "linux", windows)))]
use std::sync::Arc;

use friday_core::selftest::SelftestContext;

#[cfg(target_os = "linux")]
#[path = "writer_fixture_linux.rs"]
mod native_fixture;

#[cfg(windows)]
#[path = "writer_fixture_windows.rs"]
mod native_fixture;

#[cfg(any(target_os = "linux", windows))]
mod gui {
    use std::path::Path;
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::thread;

    use friday_core::account::Account;
    use friday_core::selftest::SelftestContext;
    use friday_core::writer::{WriterFixtureHarness, run_writer_scenarios};
    use tauri::{AppHandle, Manager, RunEvent};

    use super::super::writer_shots;
    use super::native_fixture;
    use crate::app_state::{AppState, AppStateStore};
    use crate::platform::Host;
    use crate::{writer_bridge, writer_overlay};

    pub(super) fn run_gui(ctx: &SelftestContext) -> bool {
        let shot_dir = writer_shots::parse_shot_dir(&ctx.args);
        let passed = Arc::new(AtomicBool::new(false));
        let worker_passed = Arc::clone(&passed);
        let home = ctx.home.clone();
        let settings = Arc::clone(&ctx.settings);
        let args = ctx.args.clone();

        let setup_home = home.clone();
        let setup_settings = Arc::clone(&settings);
        let builder = tauri::Builder::default()
            .invoke_handler(tauri::generate_handler![
                writer_bridge::writer_state,
                writer_bridge::writer_submit,
                writer_bridge::writer_cancel,
                writer_bridge::writer_dictate_cancel,
                writer_bridge::writer_draft_changed,
            ])
            .setup(move |app| {
                let account = Arc::new(
                    Account::from_home_and_settings(&setup_home, Arc::clone(&setup_settings))
                        .map_err(std::io::Error::other)?,
                );
                let initial = AppState::from_settings(&setup_settings);
                let _svc = writer_bridge::init_service(
                    app.handle(),
                    &setup_home,
                    &setup_settings,
                    &account,
                )?;
                app.manage(AppStateStore::new(initial));
                Ok(())
            });

        let app = match builder.build(tauri::generate_context!()) {
            Ok(app) => app,
            Err(err) => {
                eprintln!("writer: tauri build failed: {err}");
                return false;
            }
        };
        let started = AtomicBool::new(false);
        let _exit = app.run_return(move |handle, event| {
            if matches!(event, RunEvent::Ready) && !started.swap(true, Ordering::AcqRel) {
                let worker_handle = handle.clone();
                let flag = Arc::clone(&worker_passed);
                let worker_home = home.clone();
                let worker_settings = Arc::clone(&settings);
                let worker_args = args.clone();
                let worker_shots = shot_dir.clone();
                thread::spawn(move || {
                    let ok = run_worker(
                        &worker_handle,
                        &worker_home,
                        &worker_settings,
                        &worker_args,
                        worker_shots.as_deref(),
                    );
                    flag.store(ok, Ordering::Release);
                    writer_overlay::close_all(&worker_handle);
                    worker_handle.exit(i32::from(!ok));
                });
            }
        });
        passed.load(Ordering::Acquire)
    }

    fn run_worker(
        handle: &AppHandle,
        home: &friday_core::home::FridayHome,
        settings: &Arc<friday_core::settings::Settings>,
        args: &[String],
        shot_dir: Option<&Path>,
    ) -> bool {
        let host = match Host::connect() {
            Ok(host) => host,
            Err(err) => {
                eprintln!("writer: platform unavailable: {err}");
                return false;
            }
        };
        #[cfg(target_os = "linux")]
        let fixture = match native_fixture::LinuxWriterFixture::open(handle, host.field_arc()) {
            Ok(f) => Arc::new(f),
            Err(err) => {
                eprintln!("writer: {err}");
                return false;
            }
        };
        #[cfg(windows)]
        let fixture = match native_fixture::WindowsWriterFixture::open(host.field_arc()) {
            Ok(f) => Arc::new(f),
            Err(err) => {
                eprintln!("writer: {err}");
                return false;
            }
        };
        let rt = match tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
        {
            Ok(rt) => rt,
            Err(err) => {
                eprintln!("writer: runtime failed: {err}");
                fixture.close();
                return false;
            }
        };
        let harness: Arc<dyn WriterFixtureHarness> = fixture.clone();
        let ok = rt.block_on(run_writer_scenarios(home, settings, args, harness));
        let bounds = fixture.view_bounds();
        let shots_ok = shot_dir
            .is_none_or(|dir| writer_shots::capture_shots(handle, &host, &fixture, bounds, dir));
        fixture.close();
        ok && shots_ok
    }
}

pub(crate) fn run(ctx: &SelftestContext) -> bool {
    #[cfg(not(any(target_os = "linux", windows)))]
    {
        let home = ctx.home.clone();
        let settings = Arc::clone(&ctx.settings);
        let args = ctx.args.clone();
        tokio::task::block_in_place(|| {
            tokio::runtime::Handle::current().block_on(friday_core::writer::selftest::selftest(
                &home, &settings, &args,
            ))
        })
    }

    #[cfg(any(target_os = "linux", windows))]
    gui::run_gui(ctx)
}
