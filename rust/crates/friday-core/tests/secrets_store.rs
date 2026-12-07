use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use friday_core::home::FridayHome;
use friday_core::secrets::{FileSecretStore, SELFTEST_SUFFIX, Secrets};
use friday_platform::{PlatformError, SecretStore};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn std::error::Error>>;

struct FlakyStore {
    fail: AtomicBool,
}

impl SecretStore for FlakyStore {
    fn read(&self, _name: &str) -> Result<Option<Vec<u8>>, PlatformError> {
        if self.fail.load(Ordering::SeqCst) {
            Err(PlatformError::Denied { what: "keyring" })
        } else {
            Ok(Some(br#"{"k":"recovered"}"#.to_vec()))
        }
    }

    fn write(&self, _name: &str, _data: &[u8]) -> Result<(), PlatformError> {
        Ok(())
    }

    fn delete(&self, _name: &str) -> Result<(), PlatformError> {
        Ok(())
    }
}

#[test]
fn file_secret_store_permissions_roundtrip_and_path_guards() -> TestResult {
    let dir = TempDir::new()?;
    let store = FileSecretStore::new(dir.path());

    assert!(store.read("../escape").is_err());
    assert!(store.write("a/b", b"x").is_err());
    assert!(store.delete("").is_err());

    assert_eq!(store.read("item")?, None);
    store.write("item", b"{\"a\":\"secret-val\"}")?;
    assert_eq!(
        store.read("item")?,
        Some(b"{\"a\":\"secret-val\"}".to_vec())
    );

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let path = dir.path().join("item.json");
        assert_eq!(
            std::fs::metadata(&path)?.permissions().mode() & 0o777,
            0o600
        );
    }

    store.delete("item")?;
    assert_eq!(store.read("item")?, None);
    Ok(())
}

#[test]
fn secrets_caches_unavailability_until_reload_and_redacts_debug() -> TestResult {
    let store = Arc::new(FlakyStore {
        fail: AtomicBool::new(true),
    });
    let secrets = Secrets::new(Arc::clone(&store) as Arc<dyn SecretStore>, "item.selftest");
    assert!(secrets.read("k").is_none());

    store.fail.store(false, Ordering::SeqCst);
    assert!(secrets.read("k").is_none());

    secrets.reload();
    let val = secrets.read("k").ok_or("expected recovered secret")?;
    assert_eq!(val.expose(), "recovered");
    assert!(!format!("{val:?}").contains("recovered"));
    assert!(!format!("{secrets:?}").contains("recovered"));
    Ok(())
}

#[test]
fn secrets_for_home_uses_selftest_suffix_and_selftest_passes() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(Some(dir.path().to_string_lossy().as_ref()), None)?;
    let s = Secrets::for_home(&home, true);
    assert!(s.item_name().ends_with(SELFTEST_SUFFIX));
    assert!(friday_core::secrets::selftest(&home));
    Ok(())
}
