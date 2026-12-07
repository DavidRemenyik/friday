use std::ffi::{CStr, CString, c_char, c_void};
use std::fmt;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;

use friday_plugin_abi::ffi::{HostRegisterV2Fn, PluginEntryFn, PluginFreeFn};
use serde_json::{Value, json};

use super::error::PluginError;
use super::host::dispatch_by_slot;

#[cfg(unix)]
use friday_plugin_abi::ffi::HostRegisterV1Fn;

pub(super) struct LoadedLibrary {
    library: libloading::Library,
    entry: PluginEntryFn,
    free_fn: Option<PluginFreeFn>,
    #[cfg(unix)]
    legacy_slot: Option<usize>,
}

impl fmt::Debug for LoadedLibrary {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("LoadedLibrary")
            .field("has_free_fn", &self.free_fn.is_some())
            .finish_non_exhaustive()
    }
}

impl LoadedLibrary {
    pub(super) fn open(name: &str, path: &Path) -> Result<Self, PluginError> {
        let library = open_library(name, path)?;
        // SAFETY: [FFI] `friday_plugin` matches `PluginEntryFn`; pointer lifetime is tied to `library`.
        let entry = unsafe { library.get::<PluginEntryFn>(b"friday_plugin\0") }
            .map(|sym| *sym)
            .map_err(|_| PluginError::MissingSymbol {
                name: name.to_owned(),
                symbol: "friday_plugin",
            })?;
        // SAFETY: [FFI] `friday_plugin_free` matches `PluginFreeFn`; lifetime is tied to `library`.
        let free_fn = unsafe { library.get::<PluginFreeFn>(b"friday_plugin_free\0") }
            .ok()
            .map(|sym| *sym);
        #[cfg(windows)]
        if free_fn.is_none() {
            return Err(PluginError::MissingSymbol {
                name: name.to_owned(),
                symbol: "friday_plugin_free",
            });
        }
        Ok(Self {
            library,
            entry,
            free_fn,
            #[cfg(unix)]
            legacy_slot: None,
        })
    }

    pub(super) fn call(&self, request: &Value) -> Value {
        let Ok(encoded) = serde_json::to_string(request) else {
            return json!({ "error": "Could not encode extension request JSON." });
        };
        let Ok(c_req) = CString::new(encoded) else {
            return json!({ "error": "Extension request contained an interior NUL byte." });
        };
        // SAFETY: [FFI] `self.entry` is valid while `library` is alive; `c_req` is NUL-terminated.
        let raw = unsafe { (self.entry)(c_req.as_ptr()) };
        if raw.is_null() {
            return json!({ "error": "The extension returned nothing." });
        }
        // SAFETY: [FFI] `raw` is non-null and NUL-terminated per the `friday_plugin` ABI contract.
        let bytes = unsafe { CStr::from_ptr(raw) }.to_bytes().to_vec();
        self.free_extension_string(raw);
        serde_json::from_slice(&bytes)
            .unwrap_or_else(|_| json!({ "error": "The extension returned invalid JSON." }))
    }

    pub(super) fn register_host(&mut self, name: &str, slot_id: usize) -> Result<(), PluginError> {
        // SAFETY: [FFI] `friday_plugin_host_v2` matches `HostRegisterV2Fn` per extended ABI.
        let reg_v2 = unsafe {
            self.library
                .get::<HostRegisterV2Fn>(b"friday_plugin_host_v2\0")
        }
        .ok()
        .map(|sym| *sym);
        if let Some(register) = reg_v2 {
            let ctx = std::ptr::without_provenance_mut::<c_void>(slot_id);
            // SAFETY: [FFI] `register` lives inside `library`; `ctx`, callback, and free fn match v2 ABI.
            unsafe { register(ctx, host_callback_v2, host_free_c_string) };
            return Ok(());
        }
        #[cfg(windows)]
        {
            let _ = slot_id;
            Err(PluginError::MissingSymbol {
                name: name.to_owned(),
                symbol: "friday_plugin_host_v2",
            })
        }
        #[cfg(unix)]
        {
            // SAFETY: [FFI] `friday_plugin_host` matches `HostRegisterV1Fn` per legacy Mac ABI.
            let register = unsafe {
                self.library
                    .get::<HostRegisterV1Fn>(b"friday_plugin_host\0")
            }
            .map(|sym| *sym)
            .map_err(|_| PluginError::MissingSymbol {
                name: name.to_owned(),
                symbol: "friday_plugin_host",
            })?;
            let (idx, trampoline) = legacy_unix::acquire_trampoline(slot_id)?;
            self.legacy_slot = Some(idx);
            // SAFETY: [FFI] `register` lives inside `library` and `trampoline` is a static extern "C" fn.
            unsafe { register(trampoline) };
            Ok(())
        }
    }

    fn free_extension_string(&self, ptr: *mut c_char) {
        if let Some(free_fn) = self.free_fn {
            // SAFETY: [Free] `ptr` came from `self.entry` and is freed once by its paired `friday_plugin_free`.
            unsafe { free_fn(ptr) };
        } else {
            #[cfg(unix)]
            {
                // SAFETY: [Free] Legacy Unix extension without `friday_plugin_free` allocates via `strdup`.
                unsafe { libc::free(ptr.cast::<c_void>()) };
            }
        }
    }
}

#[cfg(unix)]
impl Drop for LoadedLibrary {
    fn drop(&mut self) {
        if let Some(idx) = self.legacy_slot.take() {
            legacy_unix::release_trampoline(idx);
        }
    }
}

#[cfg(unix)]
fn open_library(name: &str, path: &Path) -> Result<libloading::Library, PluginError> {
    let flags = libc::RTLD_NOW | libc::RTLD_LOCAL;
    // SAFETY: [FFI] Opens a SHA-256 verified extension library via `dlopen(RTLD_NOW | RTLD_LOCAL)`.
    let unix_lib =
        unsafe { libloading::os::unix::Library::open(Some(path), flags) }.map_err(|err| {
            PluginError::LibraryLoad {
                name: name.to_owned(),
                message: err.to_string(),
            }
        })?;
    Ok(unix_lib.into())
}

#[cfg(windows)]
fn open_library(name: &str, path: &Path) -> Result<libloading::Library, PluginError> {
    // SAFETY: [FFI] Opens a SHA-256 verified extension DLL via `LoadLibraryExW`.
    unsafe { libloading::Library::new(path) }.map_err(|err| PluginError::LibraryLoad {
        name: name.to_owned(),
        message: err.to_string(),
    })
}

unsafe extern "C" fn host_callback_v2(ctx: *mut c_void, request: *const c_char) -> *mut c_char {
    alloc_host_rust_string(&handle_raw_host_request(ctx.addr(), request))
}

unsafe extern "C" fn host_free_c_string(ptr: *mut c_char) {
    if ptr.is_null() {
        return;
    }
    // SAFETY: [Free] `ptr` was allocated by `alloc_host_rust_string` (`CString::into_raw`) and freed once.
    let _reclaimed = unsafe { CString::from_raw(ptr) };
}

fn handle_raw_host_request(slot_id: usize, request: *const c_char) -> String {
    let outcome = catch_unwind(AssertUnwindSafe(|| {
        if request.is_null() {
            return json!({ "error": "Null host request pointer." });
        }
        // SAFETY: [FFI] Extension passed a non-null NUL-terminated C string valid for this call.
        let bytes = unsafe { CStr::from_ptr(request) }.to_bytes();
        let parsed: Value = match serde_json::from_slice(bytes) {
            Ok(val) => val,
            Err(_) => return json!({ "error": "Invalid host request JSON." }),
        };
        dispatch_by_slot(slot_id, &parsed)
    }));
    let value = match outcome {
        Ok(val) => val,
        Err(_) => json!({ "error": "Host panicked while handling extension op." }),
    };
    serde_json::to_string(&value)
        .unwrap_or_else(|_| r#"{"error":"Failed to encode host reply."}"#.to_owned())
}

fn alloc_host_rust_string(text: &str) -> *mut c_char {
    let clean: String = text.chars().filter(|&ch| ch != '\0').collect();
    match CString::new(clean) {
        Ok(cstr) => cstr.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

#[cfg(unix)]
mod legacy_unix {
    use std::ffi::c_char;
    use std::sync::atomic::{AtomicUsize, Ordering};

    use friday_plugin_abi::ffi::HostCallbackV1;

    use super::handle_raw_host_request;
    use crate::plugins::error::PluginError;

    const MAX_SLOTS: usize = 8;
    static SLOTS: [AtomicUsize; MAX_SLOTS] = [const { AtomicUsize::new(0) }; MAX_SLOTS];
    const TRAMPOLINES: [HostCallbackV1; MAX_SLOTS] = [
        trampoline::<0>,
        trampoline::<1>,
        trampoline::<2>,
        trampoline::<3>,
        trampoline::<4>,
        trampoline::<5>,
        trampoline::<6>,
        trampoline::<7>,
    ];

    pub(super) fn acquire_trampoline(
        slot_id: usize,
    ) -> Result<(usize, HostCallbackV1), PluginError> {
        for (idx, cell) in SLOTS.iter().enumerate() {
            if cell
                .compare_exchange(0, slot_id, Ordering::SeqCst, Ordering::SeqCst)
                .is_ok()
                && let Some(&cb) = TRAMPOLINES.get(idx)
            {
                return Ok((idx, cb));
            }
        }
        Err(PluginError::LegacySlotsExhausted { max: MAX_SLOTS })
    }

    pub(super) fn release_trampoline(idx: usize) {
        if let Some(cell) = SLOTS.get(idx) {
            cell.store(0, Ordering::SeqCst);
        }
    }

    unsafe extern "C" fn trampoline<const N: usize>(request: *const c_char) -> *mut c_char {
        let slot_id = SLOTS.get(N).map_or(0, |c| c.load(Ordering::SeqCst));
        friday_plugin_abi::alloc_c_string(&handle_raw_host_request(slot_id, request))
    }
}
