use crate::paths::{WEBVIEW2_HKCU, WEBVIEW2_HKLM_NATIVE, WEBVIEW2_HKLM_WOW64};
use crate::version::is_valid_webview2_version;
use crate::win::SetupError;
use crate::win::authenticode::verify_microsoft_signature;
use std::fs::{self, File};
use std::io::Write;
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use windows::Win32::Networking::WinHttp::{
    WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_FLAG_SECURE, WINHTTP_QUERY_CONTENT_LENGTH,
    WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_QUERY_STATUS_CODE, WinHttpCloseHandle, WinHttpConnect,
    WinHttpOpen, WinHttpOpenRequest, WinHttpQueryDataAvailable, WinHttpQueryHeaders,
    WinHttpReadData, WinHttpReceiveResponse, WinHttpSendRequest,
};
use windows::Win32::System::Threading::CREATE_NO_WINDOW;
use windows::core::{HSTRING, PCWSTR};
use winreg::RegKey;
use winreg::enums::{HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE, KEY_READ};

const BOOTSTRAPPER_HOST: &str = "go.microsoft.com";
const BOOTSTRAPPER_PATH: &str = "/fwlink/p/?LinkId=2124703";
const ALREADY_INSTALLED_EXIT: i32 = -2_147_219_195;
const ALREADY_INSTALLED_MACHINE_EXIT: i32 = -2_147_219_416;

struct WinHttpHandle(*mut std::ffi::c_void);

impl Drop for WinHttpHandle {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: `self.0` is an owned WinHTTP handle created in this module.
            if let Err(err) = unsafe { WinHttpCloseHandle(self.0) } {
                eprintln!("WinHttpCloseHandle failed: {err}");
            }
        }
    }
}

pub fn detect_installed_version() -> Option<String> {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    let candidates = [
        (&hklm, WEBVIEW2_HKLM_WOW64),
        (&hklm, WEBVIEW2_HKLM_NATIVE),
        (&hkcu, WEBVIEW2_HKCU),
    ];
    for (root, path) in candidates {
        if let Ok(key) = root.open_subkey_with_flags(path, KEY_READ)
            && let Ok(pv) = key.get_value::<String, _>("pv")
            && is_valid_webview2_version(&pv)
        {
            return Some(pv);
        }
    }
    None
}

pub fn ensure_webview2<F>(force_missing: bool, mut on_progress: F) -> Result<String, SetupError>
where
    F: FnMut(f32, &str),
{
    if !force_missing && let Some(ver) = detect_installed_version() {
        return Ok(format!("WebView2 already installed ({ver})"));
    }

    on_progress(0.15, "Downloading WebView2 Runtime...");
    let temp_exe = bootstrapper_temp_path();
    download_bootstrapper(&temp_exe, |frac| {
        on_progress(0.15 + frac * 0.20, "Downloading WebView2 Runtime...");
    })?;

    on_progress(0.36, "Verifying Microsoft signature...");
    let signer = match verify_microsoft_signature(&temp_exe) {
        Ok(name) => name,
        Err(err) => {
            if let Err(rm_err) = fs::remove_file(&temp_exe) {
                eprintln!("remove temp bootstrapper: {rm_err}");
            }
            return Err(err);
        }
    };

    on_progress(0.40, "Installing WebView2 Runtime...");
    let status = Command::new(&temp_exe)
        .args(["/silent", "/install"])
        .creation_flags(CREATE_NO_WINDOW.0)
        .status();
    if let Err(rm_err) = fs::remove_file(&temp_exe) {
        eprintln!("remove temp bootstrapper: {rm_err}");
    }

    let exit = status.map_err(|err| SetupError::WebView2(format!("run bootstrapper: {err}")))?;
    let code = exit.code().unwrap_or(1);
    let already_present = matches!(
        code,
        ALREADY_INSTALLED_EXIT | ALREADY_INSTALLED_MACHINE_EXIT
    ) && detect_installed_version().is_some();
    if code != 0 && !already_present {
        return Err(SetupError::WebView2(format!(
            "bootstrapper exited with code {code}"
        )));
    }
    Ok(format!(
        "WebView2 bootstrapper verified ({signer}) and completed (exit {code})"
    ))
}

fn bootstrapper_temp_path() -> PathBuf {
    std::env::temp_dir().join(format!("FridayWebView2Setup-{}.exe", std::process::id()))
}

fn download_bootstrapper<F>(dest: &Path, on_chunk: F) -> Result<(), SetupError>
where
    F: FnMut(f32),
{
    let agent = HSTRING::from("FridaySetup/0.1");
    let host = HSTRING::from(BOOTSTRAPPER_HOST);
    let path = HSTRING::from(BOOTSTRAPPER_PATH);
    let verb = HSTRING::from("GET");

    // SAFETY: `agent` is a valid NUL-terminated UTF-16 string.
    let session = unsafe {
        WinHttpOpen(
            PCWSTR(agent.as_ptr()),
            WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
            PCWSTR::null(),
            PCWSTR::null(),
            0,
        )
    };
    if session.is_null() {
        return Err(SetupError::WebView2(String::from("WinHttpOpen failed")));
    }
    let _session = WinHttpHandle(session);

    // SAFETY: `session` is valid and `host` is a live UTF-16 string.
    let conn = unsafe { WinHttpConnect(session, PCWSTR(host.as_ptr()), 443, 0) };
    if conn.is_null() {
        return Err(SetupError::WebView2(String::from("WinHttpConnect failed")));
    }
    let _conn = WinHttpHandle(conn);

    // SAFETY: `conn` is valid; `verb` and `path` are live UTF-16 strings.
    let req = unsafe {
        WinHttpOpenRequest(
            conn,
            PCWSTR(verb.as_ptr()),
            PCWSTR(path.as_ptr()),
            PCWSTR::null(),
            PCWSTR::null(),
            std::ptr::null(),
            WINHTTP_FLAG_SECURE,
        )
    };
    if req.is_null() {
        return Err(SetupError::WebView2(String::from(
            "WinHttpOpenRequest failed",
        )));
    }
    let _req = WinHttpHandle(req);

    // SAFETY: `req` is a valid WinHTTP request handle.
    unsafe { WinHttpSendRequest(req, None, None, 0, 0, 0) }
        .map_err(|err| SetupError::WebView2(format!("HTTP send failed: {err}")))?;
    // SAFETY: `req` has an active sent request.
    unsafe { WinHttpReceiveResponse(req, std::ptr::null_mut()) }
        .map_err(|err| SetupError::WebView2(format!("HTTP response failed: {err}")))?;

    let status_code = query_u32_header(req, WINHTTP_QUERY_STATUS_CODE).unwrap_or(0);
    if status_code != 200 {
        return Err(SetupError::WebView2(format!(
            "download returned HTTP {status_code}"
        )));
    }

    let total_len = query_u32_header(req, WINHTTP_QUERY_CONTENT_LENGTH).unwrap_or(0);
    stream_response_to_file(req, dest, total_len, on_chunk)
}

fn stream_response_to_file<F>(
    req: *mut std::ffi::c_void,
    dest: &Path,
    total_len: u32,
    mut on_chunk: F,
) -> Result<(), SetupError>
where
    F: FnMut(f32),
{
    let mut file = File::create(dest)
        .map_err(|err| SetupError::WebView2(format!("create temp file: {err}")))?;
    let mut received: u64 = 0;
    let mut last_bucket: u32 = 0;
    let mut buf = [0_u8; 16_384];

    loop {
        let mut avail = 0_u32;
        // SAFETY: `req` has a received response and `avail` is a valid stack `u32`.
        unsafe { WinHttpQueryDataAvailable(req, &raw mut avail) }
            .map_err(|err| SetupError::WebView2(format!("query data: {err}")))?;
        if avail == 0 {
            break;
        }
        let chunk_len = usize::try_from(avail).unwrap_or(buf.len()).min(buf.len());
        let mut read = 0_u32;
        // SAFETY: `buf` has at least `chunk_len` writable bytes and `req` is valid.
        unsafe {
            WinHttpReadData(
                req,
                buf.as_mut_ptr().cast(),
                u32::try_from(chunk_len).unwrap_or(0),
                &raw mut read,
            )
        }
        .map_err(|err| SetupError::WebView2(format!("read data: {err}")))?;
        if read == 0 {
            break;
        }
        let read_usize = usize::try_from(read).unwrap_or(0);
        if let Some(slice) = buf.get(..read_usize) {
            file.write_all(slice)
                .map_err(|err| SetupError::WebView2(format!("write bootstrapper: {err}")))?;
        }
        received = received.saturating_add(u64::from(read));
        if total_len > 0 {
            let frac = (f64::from(u32::try_from(received).unwrap_or(total_len))
                / f64::from(total_len))
            .clamp(0.0, 1.0);
            #[expect(
                clippy::cast_possible_truncation,
                clippy::cast_sign_loss,
                reason = "bucket is 0..=20"
            )]
            let bucket = (frac * 20.0).floor() as u32;
            if bucket > last_bucket {
                last_bucket = bucket;
                #[expect(
                    clippy::cast_possible_truncation,
                    reason = "progress fraction 0.0..=1.0"
                )]
                on_chunk(frac as f32);
            }
        }
    }
    file.flush()
        .map_err(|err| SetupError::WebView2(format!("flush bootstrapper: {err}")))?;
    Ok(())
}

fn query_u32_header(req: *mut std::ffi::c_void, query: u32) -> Option<u32> {
    let mut val = 0_u32;
    let mut len = u32::try_from(std::mem::size_of::<u32>()).ok()?;
    // SAFETY: `req` is a valid WinHTTP request handle; `val` is sized to `len` bytes.
    unsafe {
        WinHttpQueryHeaders(
            req,
            query | WINHTTP_QUERY_FLAG_NUMBER,
            PCWSTR::null(),
            Some((&raw mut val).cast()),
            &raw mut len,
            std::ptr::null_mut(),
        )
    }
    .ok()?;
    Some(val)
}
