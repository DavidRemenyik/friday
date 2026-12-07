use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use serde_json::Value;

use crate::home::FridayHome;
use crate::settings::Settings;

use super::clock::{Clock, SystemClock};
use super::download::{build_plugin_http_client, download_verified, fetch_index};
use super::error::PluginError;
use super::index::{DEFAULT_INDEX_URL, InstalledPlugin, Listing, TargetPlatform};
use super::lifecycle::{
    LoadedPlugin, ManagerState, reload_plugins, unload_id_if_version_differs, unload_plugin,
};
use super::runtime;
use super::services::{HostServices, SpeakerFn};
use super::storage::{
    library_path, read_installed, remove_file_best_effort, write_installed_atomic,
    write_library_atomic,
};

pub struct PluginManager {
    home: FridayHome,
    settings: Arc<Settings>,
    services: Arc<dyn HostServices>,
    clock: Arc<dyn Clock>,
    http: reqwest::Client,
    target: TargetPlatform,
    state: Mutex<ManagerState>,
}

impl fmt::Debug for PluginManager {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PluginManager")
            .field("home", &self.home)
            .field("target", &self.target)
            .finish_non_exhaustive()
    }
}

impl PluginManager {
    pub fn new(
        home: FridayHome,
        settings: Arc<Settings>,
        services: Arc<dyn HostServices>,
    ) -> Result<Self, PluginError> {
        Self::with_clock_and_target(
            home,
            settings,
            services,
            Arc::new(SystemClock::new()),
            TargetPlatform::current(),
        )
    }

    pub fn with_clock_and_target(
        home: FridayHome,
        settings: Arc<Settings>,
        services: Arc<dyn HostServices>,
        clock: Arc<dyn Clock>,
        target: TargetPlatform,
    ) -> Result<Self, PluginError> {
        let http = build_plugin_http_client()?;
        Ok(Self {
            home,
            settings,
            services,
            clock,
            http,
            target,
            state: Mutex::new(ManagerState::default()),
        })
    }

    pub fn start(&self) {
        let saved = read_installed(&self.home);
        self.lock_state().installed = saved;
        reload_plugins(&self.home, &self.services, &self.state);
    }

    pub fn index_url(&self) -> String {
        self.settings
            .raw_string("pluginIndexURL")
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| DEFAULT_INDEX_URL.to_owned())
    }

    pub fn installed(&self) -> Vec<InstalledPlugin> {
        self.lock_state().installed.clone()
    }

    pub fn problems(&self) -> BTreeMap<String, String> {
        self.lock_state().problems.clone()
    }

    pub fn store(&self) -> Vec<Listing> {
        self.lock_state().store.clone()
    }

    pub fn store_problem(&self) -> Option<String> {
        self.lock_state().store_problem.clone()
    }

    pub async fn refresh_store(&self) -> Result<(), PluginError> {
        let url = self.index_url();
        match fetch_index(&self.http, &url).await {
            Ok(index) => {
                let mut guard = self.lock_state();
                guard.store = index.extensions;
                guard.store_problem = None;
                Ok(())
            }
            Err(err) => {
                self.lock_state().store_problem = Some(format!("Could not load the store: {err}"));
                Err(err)
            }
        }
    }

    pub async fn install(&self, listing: &Listing) -> Result<(), PluginError> {
        let result = self.install_inner(listing).await;
        if let Err(ref err) = result {
            self.lock_state()
                .problems
                .insert(listing.id.clone(), err.to_string());
        }
        result
    }

    async fn install_inner(&self, listing: &Listing) -> Result<(), PluginError> {
        let download = if listing.app.is_some() {
            listing
                .resolve_plugin_download(self.target)?
                .ok_or_else(|| PluginError::UnsupportedPlatform {
                    id: listing.id.clone(),
                    target: self.target.key().to_owned(),
                })?
        } else {
            listing.resolve_download(self.target)?
        };
        let bytes = download_verified(&self.http, &download.url, &download.sha256).await?;
        let dest = library_path(&self.home, &listing.id, &listing.version)?;
        let old_path = unload_id_if_version_differs(
            &self.home,
            &self.services,
            &self.state,
            &listing.id,
            &listing.version,
        );
        write_library_atomic(&self.home, &dest, &bytes)?;
        if let Some(old) = old_path {
            remove_file_best_effort(&old);
        }
        let snapshot = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            guard.installed.retain(|item| item.listing.id != listing.id);
            guard.installed.push(InstalledPlugin {
                listing: listing.clone(),
                enabled: true,
            });
            guard.installed.clone()
        };
        write_installed_atomic(&self.home, &snapshot)?;
        reload_plugins(&self.home, &self.services, &self.state);
        Ok(())
    }

    pub fn set_enabled(&self, id: &str, enabled: bool) -> Result<(), PluginError> {
        let snapshot = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let Some(item) = guard.installed.iter_mut().find(|i| i.listing.id == id) else {
                return Ok(());
            };
            item.enabled = enabled;
            guard.installed.clone()
        };
        write_installed_atomic(&self.home, &snapshot)?;
        reload_plugins(&self.home, &self.services, &self.state);
        Ok(())
    }

    pub fn uninstall(&self, id: &str) -> Result<(), PluginError> {
        let (removed, snapshot) = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let removed = guard
                .installed
                .iter()
                .find(|item| item.listing.id == id)
                .cloned();
            if removed.is_none() {
                return Ok(());
            }
            guard.installed.retain(|item| item.listing.id != id);
            (removed, guard.installed.clone())
        };
        write_installed_atomic(&self.home, &snapshot)?;
        reload_plugins(&self.home, &self.services, &self.state);
        if let Some(item) = removed
            && let Ok(path) = library_path(&self.home, &item.listing.id, &item.listing.version)
        {
            remove_file_best_effort(&path);
        }
        Ok(())
    }

    pub fn declarations(&self, live: bool) -> Vec<Value> {
        runtime::declarations(&self.loaded_snapshot(), live)
    }

    pub fn instruction_block(&self) -> String {
        runtime::instruction_block(&self.loaded_snapshot())
    }

    pub fn narrated(&self) -> BTreeSet<String> {
        runtime::narrated(&self.loaded_snapshot())
    }

    pub fn call_tool(
        &self,
        tool_name: &str,
        arguments: &Value,
        speaker: Option<SpeakerFn>,
    ) -> Option<Value> {
        runtime::call_tool(&self.loaded_snapshot(), tool_name, arguments, speaker)
    }

    pub fn turn(&self, runner: &str, arguments: &[String], folder: &str) -> Value {
        runtime::turn(&self.loaded_snapshot(), runner, arguments, folder)
    }

    pub fn stop(&self, reason: &str) {
        runtime::stop(&self.loaded_snapshot(), &self.services, reason);
    }

    pub fn tick_due(&self) -> Vec<String> {
        let loaded = self.loaded_snapshot();
        runtime::tick_due(
            &loaded,
            || self.loaded_snapshot(),
            self.clock.as_ref(),
            &self.services,
        )
    }

    pub fn shutdown(&self) {
        let previous = std::mem::take(&mut self.lock_state().loaded);
        for plugin in previous {
            unload_plugin(&self.services, &plugin);
        }
    }

    fn loaded_snapshot(&self) -> Vec<Arc<LoadedPlugin>> {
        self.lock_state().loaded.clone()
    }

    fn lock_state(&self) -> MutexGuard<'_, ManagerState> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl Drop for PluginManager {
    fn drop(&mut self) {
        self.shutdown();
    }
}
