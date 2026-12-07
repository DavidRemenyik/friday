mod file_store;

use std::collections::BTreeMap;
use std::fmt;
use std::sync::{Arc, Mutex, PoisonError};

use friday_platform::SecretStore;

use crate::account::SecretString;
use crate::home::FridayHome;
use crate::log::Log;

pub use file_store::FileSecretStore;

pub const SERVICE: &str = "com.kristianvastveit.friday.keys";
pub const SELFTEST_SUFFIX: &str = ".selftest";
pub const ACCOUNT: &str = "friday-secrets";

#[derive(Default)]
struct CacheState {
    cache: Option<BTreeMap<String, SecretString>>,
    unavailable: bool,
}

pub struct Secrets {
    store: Arc<dyn SecretStore>,
    item_name: String,
    state: Mutex<CacheState>,
}

impl fmt::Debug for Secrets {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Secrets")
            .field("item_name", &self.item_name)
            .finish_non_exhaustive()
    }
}

impl Secrets {
    pub fn new(store: Arc<dyn SecretStore>, item_name: impl Into<String>) -> Self {
        Self {
            store,
            item_name: item_name.into(),
            state: Mutex::new(CacheState::default()),
        }
    }

    pub fn for_home(home: &FridayHome, selftest: bool) -> Self {
        let store = Arc::new(FileSecretStore::new(home.path()));
        let item_name = if selftest {
            format!("{ACCOUNT}{SELFTEST_SUFFIX}")
        } else {
            ACCOUNT.to_owned()
        };
        Self::new(store, item_name)
    }

    pub fn item_name(&self) -> &str {
        &self.item_name
    }

    pub fn read(&self, key: &str) -> Option<SecretString> {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        self.load_locked(&mut guard)?.get(key).cloned()
    }

    pub fn reload(&self) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.cache = None;
        guard.unavailable = false;
    }

    pub fn write(&self, key: &str, value: &str) -> bool {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        let Some(mut all) = self
            .fetch_existing()
            .or_else(|| self.load_locked(&mut guard))
        else {
            return false;
        };
        let next = if value.is_empty() {
            None
        } else {
            Some(SecretString::new(value))
        };
        if all.get(key) == next.as_ref() {
            guard.cache = Some(all);
            return true;
        }
        match next {
            Some(secret) => {
                all.insert(key.to_owned(), secret);
            }
            None => {
                all.remove(key);
            }
        }
        if !self.store_all(&all) {
            return false;
        }
        guard.cache = Some(all);
        true
    }

    fn load_locked(&self, state: &mut CacheState) -> Option<BTreeMap<String, SecretString>> {
        if let Some(cache) = &state.cache {
            return Some(cache.clone());
        }
        if state.unavailable {
            return None;
        }
        match self.store.read(&self.item_name) {
            Ok(Some(bytes)) => {
                let map = decode_map(&bytes);
                state.cache = Some(map.clone());
                Some(map)
            }
            Ok(None) => {
                let empty = BTreeMap::new();
                state.cache = Some(empty.clone());
                Some(empty)
            }
            Err(err) => {
                state.unavailable = true;
                Log::write(&format!(
                    "secrets: store read failed ({err}); not retrying until reload"
                ));
                None
            }
        }
    }

    fn fetch_existing(&self) -> Option<BTreeMap<String, SecretString>> {
        match self.store.read(&self.item_name) {
            Ok(Some(bytes)) => Some(decode_map(&bytes)),
            Ok(None) | Err(_) => None,
        }
    }

    fn store_all(&self, all: &BTreeMap<String, SecretString>) -> bool {
        if all.is_empty() {
            if let Err(err) = self.store.delete(&self.item_name) {
                Log::write(&format!("secrets: store delete failed ({err})"));
                return false;
            }
            return true;
        }
        let Ok(data) = serde_json::to_vec(all) else {
            return false;
        };
        if let Err(err) = self.store.write(&self.item_name, &data) {
            Log::write(&format!("secrets: store write failed ({err})"));
            return false;
        }
        true
    }
}

fn decode_map(bytes: &[u8]) -> BTreeMap<String, SecretString> {
    serde_json::from_slice::<BTreeMap<String, SecretString>>(bytes).unwrap_or_default()
}

pub fn selftest(home: &FridayHome) -> bool {
    let secrets = Secrets::for_home(home, true);
    if !secrets.item_name().ends_with(SELFTEST_SUFFIX) {
        println!("secrets selftest: refusing to run on the real secrets item");
        return false;
    }
    let reset = || {
        secrets.reload();
        let _removed = secrets.store.delete(secrets.item_name());
    };
    reset();
    let _cleanup = scopeguard::guard((), |()| reset());

    if secrets.read("a").is_some()
        || !secrets.write("a", "one")
        || !secrets.write("b", "two")
        || secrets.read("a").as_ref().map(SecretString::expose) != Some("one")
    {
        println!("secrets selftest: write failed");
        return false;
    }
    if !secrets.write("a", "") || secrets.read("a").is_some() {
        println!("secrets selftest: clear failed");
        return false;
    }
    secrets.reload();
    if secrets.read("b").as_ref().map(SecretString::expose) != Some("two")
        || secrets.fetch_existing().map(|m| m.len()) != Some(1)
    {
        println!("secrets selftest: reload failed");
        return false;
    }
    if !secrets.write("b", "") || secrets.fetch_existing().is_some() {
        println!("secrets selftest: empty store left an item");
        return false;
    }
    println!("secrets selftest: passed");
    true
}
