# `friday-plugin-abi`

Shared ABI contract and safe C FFI helpers for native Friday extensions on macOS, Linux, and Windows.

## Exported C Symbols

An extension is a native dynamic library (`.dylib` on macOS, `.so` on Linux, `.dll` on Windows).

| Symbol | Signature | Requirement |
|---|---|---|
| `friday_plugin` | `char* friday_plugin(const char* request_json)` | Required on all platforms. Unchanged from the Mac contract. |
| `friday_plugin_free` | `void friday_plugin_free(char* ptr)` | Required on Windows; optional on Unix (preferred when present; Unix hosts fall back to C `free` for legacy Swift/C extensions). Accepting `NULL` as a no-op is required. |
| `friday_plugin_host_v2` | `void friday_plugin_host_v2(void* ctx, char* (*cb)(void* ctx, const char* req), void (*free_reply)(char* ptr))` | Required on Windows when `uses` is non-empty; preferred on Unix when `uses` is non-empty. |
| `friday_plugin_host` | `void friday_plugin_host(char* (*cb)(const char* req))` | Legacy Mac v1 symbol. Still exported by `export_plugin!` so one Rust extension source builds and runs on the existing Swift Mac host as well as the Rust host on macOS, Linux, and Windows. |

## String Ownership Across the FFI Boundary

On macOS, the original Swift host (`Sources/Friday/Plugins.swift`) allocates replies with `strdup` and expects the caller on the other side to call C `free`. On Windows, calling `free` across a DLL boundary is undefined behavior because the host executable and an extension DLL may link against separate CRT/allocator heaps.

The extended contract guarantees **every side frees only strings it allocated**:

1. **Extension -> Host (`friday_plugin` return value):**
   - The extension allocates the NUL-terminated UTF-8 JSON reply.
   - The host copies the bytes, then calls the extension's `friday_plugin_free(reply)`.
   - On Unix, `friday-plugin-abi` allocates with `libc::malloc` and frees with `libc::free` inside `friday_plugin_free`. This keeps the exact same compiled `.dylib` compatible with both the Rust host (calls `friday_plugin_free`) and released Swift Mac hosts (calls C `free`).
   - On Windows, `friday-plugin-abi` allocates with `CString::into_raw` and frees with `CString::from_raw` inside `friday_plugin_free`. The Rust host refuses to load a Windows DLL that does not export `friday_plugin_free`.
2. **Host -> Extension (host callback return value):**
   - When the host registers `friday_plugin_host_v2(ctx, cb, free_reply)`, the extension invokes `cb(ctx, req)`, copies the reply bytes, and calls `free_reply(reply)`. The host reclaims the string in its own allocator.
   - When loaded by a legacy Swift Mac host that calls only `friday_plugin_host(cb)`, `friday-plugin-abi` frees the reply with `libc::free` on Unix. On Windows, v1 registration without a host free function is rejected by the Rust host at load time.

## Caller Context (`ctx`)

`friday_plugin_host_v2` passes an opaque `void* ctx` token unique to each loaded extension instance. The extension MUST pass `ctx` back verbatim on every call to `cb(ctx, req)` and MUST NOT dereference it. The Rust host maps `ctx` to that extension's declared `uses` capabilities and provider lease, and enforces permissions before running any host op.

Extensions may call the host callback from any thread they spawn; `ctx` does not depend on thread-local storage.

## Host-to-Extension Ops (`friday_plugin`)

All requests and replies are UTF-8 JSON objects. Panics inside Rust extensions are caught at the FFI boundary and returned as `{"error": "..."}`; unwinding across `extern "C"` never occurs.

| `op` | Request JSON | Reply JSON |
|---|---|---|
| `describe` | `{"op":"describe","friday":1}` | `{"tools":[{"name","description","parameters","narrates"?,"voice"?}],"instructions"?,"tick"?,"uses"?}` |
| `call` | `{"op":"call","tool":"...","arguments":{...},"spoken":false}` | Arbitrary JSON object (`error` for failure, `note`/`summary` optional) |
| `tick` | `{"op":"tick"}` | `{"note":"..."}` or `{}` |
| `load` | `{"op":"load","lease":"..."}` | `{"note":"..."}`, `{"error":"..."}`, or `{}` (called when `uses` includes `provider`) |
| `stop` | `{"op":"stop","reason":"..."}` | `{}` (called when `uses` is non-empty) |
| `unload` | `{"op":"unload"}` | `{}` (called on disable, uninstall, update, or shutdown) |
| `turn` | `{"op":"turn","arguments":[...],"folder":"..."}` | `{"turn":{"threadId","status","reply","error","pendingRequests"}}` or `{"error":"..."}` |

## Extension-to-Host Ops (Host Callback)

| Required `uses` | `op` | Request fields | Reply fields |
|---|---|---|---|
| `screen` | `capture` | `maxWidth` (default 1440), `quality` (default 0.7) | `{"jpeg": "<base64>"}` |
| `screen` | `settle` | | `{}` |
| `input` | `act` | `name`, `arguments` | action result JSON |
| `model` | `provider` | | `{"available", "local", "openAI"}` |
| `model` | `generate` | `body` | `{"turn": ...}` |
| `model` | `cancel` | | `{}` |
| `voice` | `say` | `text` | `{}` |
| `voice` | `status` | `text` (no `lease` field) | `{}` |
| `provider` | `status` | `lease`, `text` | `{}` |
| `provider` | `model` | `lease`, optional `url`, `model`, `visionURL`, `visionModel` | `{}` or `{"error": "..."}` |
| `tasks` | `tasks` | | `{"tasks": [...]}` |
| `tasks` | `read` | `id`, optional `limit` | `{"id", "messages": [...]}` |
| `tasks` | `reply` | `id`, `text` | `{"sent": true}` |
| `tasks` | `answer` | `id`, `answers` | `{"answered": true}` |
| `tasks` | `handoff` | `runner`, `goal`, `folder`, `agent` | `{"started": true}` |
| `account` | `account` | | `{"gateway", "token"}` |
| any (non-empty `uses`) | `log` | `text` | `{}` |
