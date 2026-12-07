use crate::win::SetupError;
use std::ffi::OsString;
use std::os::windows::ffi::OsStringExt;
use std::path::Path;
use windows::Win32::Foundation::{HANDLE, HWND};
use windows::Win32::Security::Cryptography::{
    CERT_FIND_SUBJECT_CERT, CERT_INFO, CERT_NAME_SIMPLE_DISPLAY_TYPE,
    CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED, CERT_QUERY_FORMAT_FLAG_BINARY,
    CERT_QUERY_OBJECT_FILE, CMSG_SIGNER_INFO, CMSG_SIGNER_INFO_PARAM, CertCloseStore,
    CertFindCertificateInStore, CertFreeCertificateContext, CertGetNameStringW, CryptMsgClose,
    CryptMsgGetParam, CryptQueryObject, HCERTSTORE, PKCS_7_ASN_ENCODING, X509_ASN_ENCODING,
};
use windows::Win32::Security::WinTrust::{
    WINTRUST_ACTION_GENERIC_VERIFY_V2, WINTRUST_DATA, WINTRUST_DATA_0, WINTRUST_FILE_INFO,
    WTD_CHOICE_FILE, WTD_REVOKE_NONE, WTD_STATEACTION_CLOSE, WTD_STATEACTION_VERIFY, WTD_UI_NONE,
    WinVerifyTrust,
};
use windows::core::{HSTRING, PCWSTR};

const MICROSOFT_SIGNER: &str = "Microsoft Corporation";

pub fn verify_microsoft_signature(path: &Path) -> Result<String, SetupError> {
    let wide_path = HSTRING::from(path.as_os_str());
    verify_wintrust(&wide_path)?;
    let signer = extract_signer_name(&wide_path)?;
    if signer != MICROSOFT_SIGNER {
        return Err(SetupError::WebView2(format!(
            "unexpected bootstrapper signer: {signer}"
        )));
    }
    Ok(signer)
}

fn verify_wintrust(wide_path: &HSTRING) -> Result<(), SetupError> {
    let mut file_info = WINTRUST_FILE_INFO {
        cbStruct: u32::try_from(std::mem::size_of::<WINTRUST_FILE_INFO>()).unwrap_or(0),
        pcwszFilePath: PCWSTR(wide_path.as_ptr()),
        hFile: HANDLE::default(),
        pgKnownSubject: std::ptr::null_mut(),
    };

    let mut data = WINTRUST_DATA {
        cbStruct: u32::try_from(std::mem::size_of::<WINTRUST_DATA>()).unwrap_or(0),
        dwUIChoice: WTD_UI_NONE,
        fdwRevocationChecks: WTD_REVOKE_NONE,
        dwUnionChoice: WTD_CHOICE_FILE,
        Anonymous: WINTRUST_DATA_0 {
            pFile: &raw mut file_info,
        },
        dwStateAction: WTD_STATEACTION_VERIFY,
        ..WINTRUST_DATA::default()
    };

    let mut action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    // SAFETY: `action` and `data` are valid, properly sized WinTrust structs pointing to live `file_info` and `wide_path`.
    let status =
        unsafe { WinVerifyTrust(HWND::default(), &raw mut action, (&raw mut data).cast()) };

    data.dwStateAction = WTD_STATEACTION_CLOSE;
    // SAFETY: `WTD_STATEACTION_CLOSE` releases state allocated by the matching `WTD_STATEACTION_VERIFY` call.
    let _ = unsafe { WinVerifyTrust(HWND::default(), &raw mut action, (&raw mut data).cast()) };

    if status != 0 {
        return Err(SetupError::WebView2(format!(
            "Authenticode verification failed (0x{status:08x})"
        )));
    }
    Ok(())
}

fn extract_signer_name(wide_path: &HSTRING) -> Result<String, SetupError> {
    let mut store = HCERTSTORE::default();
    let mut msg: *mut std::ffi::c_void = std::ptr::null_mut();

    // SAFETY: `wide_path` is a live NUL-terminated UTF-16 file path; output pointers are valid stack locals.
    unsafe {
        CryptQueryObject(
            CERT_QUERY_OBJECT_FILE,
            wide_path.as_ptr().cast(),
            CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED,
            CERT_QUERY_FORMAT_FLAG_BINARY,
            0,
            None,
            None,
            None,
            Some(&raw mut store),
            Some(&raw mut msg),
            None,
        )
    }
    .map_err(|err| SetupError::WebView2(format!("read signature metadata: {err}")))?;

    let result = read_signer_from_store(store, msg);

    if !msg.is_null() {
        // SAFETY: `msg` was returned by `CryptQueryObject` and is closed once here.
        if let Err(err) = unsafe { CryptMsgClose(Some(msg)) } {
            eprintln!("CryptMsgClose failed: {err}");
        }
    }
    if !store.is_invalid() {
        // SAFETY: `store` was returned by `CryptQueryObject` and is closed once here.
        if let Err(err) = unsafe { CertCloseStore(Some(store), 0) } {
            eprintln!("CertCloseStore failed: {err}");
        }
    }

    result
}

fn read_signer_from_store(
    store: HCERTSTORE,
    msg: *mut std::ffi::c_void,
) -> Result<String, SetupError> {
    let mut size = 0_u32;
    // SAFETY: `msg` is a valid `HCRYPTMSG` from `CryptQueryObject`; querying size passes `None` for buffer.
    unsafe { CryptMsgGetParam(msg, CMSG_SIGNER_INFO_PARAM, 0, None, &raw mut size) }
        .map_err(|err| SetupError::WebView2(format!("signer info size: {err}")))?;

    let mut buf = vec![0_u8; usize::try_from(size).unwrap_or(0)];
    // SAFETY: `buf` has length `size` matching the size reported by `CryptMsgGetParam`.
    unsafe {
        CryptMsgGetParam(
            msg,
            CMSG_SIGNER_INFO_PARAM,
            0,
            Some(buf.as_mut_ptr().cast()),
            &raw mut size,
        )
    }
    .map_err(|err| SetupError::WebView2(format!("signer info read: {err}")))?;

    if buf.len() < std::mem::size_of::<CMSG_SIGNER_INFO>() {
        return Err(SetupError::WebView2(String::from("truncated signer info")));
    }

    // SAFETY: `buf` was populated by `CryptMsgGetParam(CMSG_SIGNER_INFO_PARAM)` and checked for size.
    let signer_info = unsafe { std::ptr::read_unaligned(buf.as_ptr().cast::<CMSG_SIGNER_INFO>()) };
    let cert_info = CERT_INFO {
        Issuer: signer_info.Issuer,
        SerialNumber: signer_info.SerialNumber,
        ..CERT_INFO::default()
    };

    // SAFETY: `store` is valid and `cert_info` holds valid issuer/serial blobs referencing `buf`.
    let cert_ctx = unsafe {
        CertFindCertificateInStore(
            store,
            X509_ASN_ENCODING | PKCS_7_ASN_ENCODING,
            0,
            CERT_FIND_SUBJECT_CERT,
            Some((&raw const cert_info).cast()),
            None,
        )
    };
    if cert_ctx.is_null() {
        return Err(SetupError::WebView2(String::from(
            "signer certificate not found in signature",
        )));
    }

    let mut name_buf = [0_u16; 256];
    // SAFETY: `cert_ctx` is a non-null certificate context and `name_buf` is writable.
    let written = unsafe {
        CertGetNameStringW(
            cert_ctx,
            CERT_NAME_SIMPLE_DISPLAY_TYPE,
            0,
            None,
            Some(&mut name_buf),
        )
    };
    // SAFETY: `cert_ctx` was returned by `CertFindCertificateInStore` and is freed once here.
    if !unsafe { CertFreeCertificateContext(Some(cert_ctx)) }.as_bool() {
        eprintln!("CertFreeCertificateContext returned false");
    }

    let len = usize::try_from(written.saturating_sub(1))
        .unwrap_or(0)
        .min(name_buf.len());
    let slice = name_buf.get(..len).unwrap_or(&[]);
    Ok(OsString::from_wide(slice).to_string_lossy().into_owned())
}
