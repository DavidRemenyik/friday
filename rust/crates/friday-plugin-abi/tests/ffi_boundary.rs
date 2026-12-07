use std::ffi::{CStr, CString, c_char, c_void};
use std::sync::atomic::{AtomicUsize, Ordering};

use friday_plugin_abi::{
    DescribeReply, HostClient, Plugin, ToolSpec, alloc_c_string, dispatch_plugin_call,
    free_c_string, register_host_v2,
};
use serde_json::{Value, json};

type TestResult = Result<(), Box<dyn std::error::Error>>;

struct TestPlugin;

impl Plugin for TestPlugin {
    fn describe(&self, friday_version: u32) -> DescribeReply {
        DescribeReply {
            tools: vec![ToolSpec {
                name: "test_ping".to_owned(),
                description: Some(format!("v{friday_version}")),
                parameters: None,
                narrates: true,
                voice: false,
            }],
            instructions: Some("Use test_ping.".to_owned()),
            tick: Some(60.0),
            uses: vec!["model".to_owned()],
        }
    }

    fn call(&self, tool: &str, arguments: Value, spoken: bool) -> Value {
        assert!(tool != "panic", "intentional test panic");
        json!({ "tool": tool, "arguments": arguments, "spoken": spoken })
    }
}

fn call_and_decode(plugin: &dyn Plugin, req: &Value) -> Result<Value, Box<dyn std::error::Error>> {
    let encoded = serde_json::to_string(req)?;
    let c_req = CString::new(encoded)?;
    // SAFETY: `c_req` is a valid NUL-terminated C string for this call.
    let raw = unsafe { dispatch_plugin_call(plugin, c_req.as_ptr()) };
    assert!(!raw.is_null());
    // SAFETY: `raw` is non-null and NUL-terminated per `dispatch_plugin_call`.
    let text = unsafe { CStr::from_ptr(raw) }.to_str()?.to_owned();
    // SAFETY: `raw` was returned by `dispatch_plugin_call` and is freed once here.
    unsafe { free_c_string(raw) };
    Ok(serde_json::from_str(&text)?)
}

#[test]
fn string_roundtrip_and_null_free_are_sound() -> TestResult {
    let raw = alloc_c_string("{\"ok\":true}");
    assert!(!raw.is_null());
    // SAFETY: `raw` came from `alloc_c_string` and is non-null.
    let s = unsafe { CStr::from_ptr(raw) }.to_str()?;
    assert_eq!(s, "{\"ok\":true}");
    // SAFETY: `raw` came from `alloc_c_string` and is freed once.
    unsafe { free_c_string(raw) };
    // SAFETY: null pointer free must be a no-op.
    unsafe { free_c_string(std::ptr::null_mut()) };
    Ok(())
}

#[test]
fn dispatch_handles_describe_call_null_and_panic_without_unwinding() -> TestResult {
    let plugin = TestPlugin;
    let desc = call_and_decode(&plugin, &json!({ "op": "describe", "friday": 1 }))?;
    assert_eq!(desc.pointer("/tools/0/name"), Some(&json!("test_ping")));
    assert_eq!(desc.pointer("/tools/0/narrates"), Some(&json!(true)));
    assert_eq!(desc.get("instructions"), Some(&json!("Use test_ping.")));

    let called = call_and_decode(
        &plugin,
        &json!({ "op": "call", "tool": "test_ping", "arguments": { "k": 1 }, "spoken": true }),
    )?;
    assert_eq!(called.get("spoken"), Some(&json!(true)));
    assert_eq!(called.pointer("/arguments/k"), Some(&json!(1)));

    // SAFETY: null pointer is explicitly handled by `dispatch_plugin_call`.
    let null_reply = unsafe { dispatch_plugin_call(&plugin, std::ptr::null()) };
    assert!(!null_reply.is_null());
    // SAFETY: `null_reply` is non-null and NUL-terminated.
    let null_json: Value = serde_json::from_str(unsafe { CStr::from_ptr(null_reply) }.to_str()?)?;
    // SAFETY: `null_reply` was allocated by `dispatch_plugin_call`.
    unsafe { free_c_string(null_reply) };
    assert!(null_json.get("error").is_some());

    let panicked = call_and_decode(
        &plugin,
        &json!({ "op": "call", "tool": "panic", "arguments": {} }),
    )?;
    assert!(
        panicked
            .get("error")
            .and_then(Value::as_str)
            .is_some_and(|msg| msg.contains("Extension panicked"))
    );
    Ok(())
}

static HOST_FREE_COUNT: AtomicUsize = AtomicUsize::new(0);
static HOST_CTX_SEEN: AtomicUsize = AtomicUsize::new(0);

unsafe extern "C" fn test_host_cb(ctx: *mut c_void, request: *const c_char) -> *mut c_char {
    HOST_CTX_SEEN.store(ctx.addr(), Ordering::SeqCst);
    // SAFETY: `request` is a valid NUL-terminated C string passed by `HostClient`.
    let req_bytes = unsafe { CStr::from_ptr(request) }.to_bytes();
    let reply = match serde_json::from_slice::<Value>(req_bytes) {
        Ok(req) => json!({ "echoed_op": req.get("op").cloned().unwrap_or(Value::Null) }),
        Err(err) => json!({ "error": err.to_string() }),
    };
    match CString::new(reply.to_string()) {
        Ok(cstr) => cstr.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

unsafe extern "C" fn test_host_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        HOST_FREE_COUNT.fetch_add(1, Ordering::SeqCst);
        // SAFETY: `ptr` was created with `CString::into_raw` in `test_host_cb`.
        let _reclaimed = unsafe { CString::from_raw(ptr) };
    }
}

#[test]
fn host_v2_callback_passes_ctx_and_frees_with_host_free_fn() {
    let before = HOST_FREE_COUNT.load(Ordering::SeqCst);
    let token = std::ptr::without_provenance_mut::<c_void>(0x1234);
    register_host_v2(token, test_host_cb, test_host_free);
    let reply = HostClient.call_value(&json!({ "op": "log", "text": "hi" }));
    assert_eq!(reply.get("echoed_op"), Some(&json!("log")));
    assert_eq!(HOST_CTX_SEEN.load(Ordering::SeqCst), 0x1234);
    assert_eq!(HOST_FREE_COUNT.load(Ordering::SeqCst), before + 1);
}
