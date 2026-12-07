use std::path::Path;

use crate::error::UpdaterError;

pub const EXPECTED_WINDOWS_SIGNER: &str = "AGROINTEL AS";

pub trait AuthenticodeVerifier: Send + Sync {
    fn verify_signer(&self, path: &Path, expected_signer: &str) -> Result<String, UpdaterError>;
}

#[derive(Debug, Default, Clone, Copy)]
pub struct SystemAuthenticodeVerifier;

impl AuthenticodeVerifier for SystemAuthenticodeVerifier {
    fn verify_signer(&self, path: &Path, expected_signer: &str) -> Result<String, UpdaterError> {
        verify_windows_authenticode(path, expected_signer)
    }
}

#[cfg(windows)]
pub fn verify_windows_authenticode(
    path: &Path,
    expected_signer: &str,
) -> Result<String, UpdaterError> {
    win_impl::verify(path, expected_signer)
}

#[cfg(not(windows))]
pub fn verify_windows_authenticode(
    _path: &Path,
    _expected_signer: &str,
) -> Result<String, UpdaterError> {
    Err(UpdaterError::AuthenticodeInvalid(
        "Authenticode verification is only supported on Windows".to_owned(),
    ))
}

#[cfg(windows)]
mod win_impl {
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
        WTD_CHOICE_FILE, WTD_REVOKE_NONE, WTD_STATEACTION_CLOSE, WTD_STATEACTION_VERIFY,
        WTD_UI_NONE, WinVerifyTrust,
    };
    use windows::core::{HSTRING, PCWSTR};

    use crate::error::UpdaterError;

    pub(super) fn verify(path: &Path, expected_signer: &str) -> Result<String, UpdaterError> {
        let wide_path = HSTRING::from(path.as_os_str());
        verify_wintrust(&wide_path)?;
        let signer = extract_signer_name(&wide_path)?;
        if signer != expected_signer {
            return Err(UpdaterError::AuthenticodeInvalid(format!(
                "signer '{signer}' does not match expected '{expected_signer}'"
            )));
        }
        Ok(signer)
    }

    fn verify_wintrust(wide_path: &HSTRING) -> Result<(), UpdaterError> {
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
        // SAFETY: [Category 8 - FFI Boundary] `action`, `data`, `file_info`, and `wide_path` are
        // stack-allocated, initialized with exact `cbStruct` sizes, and stay live for the call.
        let status =
            unsafe { WinVerifyTrust(HWND::default(), &raw mut action, (&raw mut data).cast()) };
        data.dwStateAction = WTD_STATEACTION_CLOSE;
        // SAFETY: [Category 8 - FFI Boundary] Matches `WTD_STATEACTION_VERIFY` above to release
        // WinTrust state allocated for `data`.
        let _closed =
            unsafe { WinVerifyTrust(HWND::default(), &raw mut action, (&raw mut data).cast()) };
        if status != 0 {
            return Err(UpdaterError::AuthenticodeInvalid(format!(
                "WinVerifyTrust failed (0x{status:08x})"
            )));
        }
        Ok(())
    }

    fn extract_signer_name(wide_path: &HSTRING) -> Result<String, UpdaterError> {
        let mut store = HCERTSTORE::default();
        let mut msg: *mut std::ffi::c_void = std::ptr::null_mut();
        // SAFETY: [Category 8 - FFI Boundary] `wide_path` is a live NUL-terminated UTF-16 string;
        // `store` and `msg` are valid writable out-parameters.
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
        .map_err(|err| {
            UpdaterError::AuthenticodeInvalid(format!("CryptQueryObject failed: {err}"))
        })?;

        let result = read_signer(store, msg);

        if !msg.is_null() {
            // SAFETY: [Category 12 - Double Free] `msg` came from `CryptQueryObject` and is closed once here.
            let _closed = unsafe { CryptMsgClose(Some(msg)) };
        }
        if !store.is_invalid() {
            // SAFETY: [Category 12 - Double Free] `store` came from `CryptQueryObject` and is closed once here.
            let _closed = unsafe { CertCloseStore(Some(store), 0) };
        }
        result
    }

    fn read_signer(store: HCERTSTORE, msg: *mut std::ffi::c_void) -> Result<String, UpdaterError> {
        let mut size = 0_u32;
        // SAFETY: [Category 8 - FFI Boundary] `msg` is a valid HCRYPTMSG; `None` queries required byte size.
        unsafe { CryptMsgGetParam(msg, CMSG_SIGNER_INFO_PARAM, 0, None, &raw mut size) }
            .map_err(|err| UpdaterError::AuthenticodeInvalid(format!("signer info size: {err}")))?;

        let mut buf = vec![0_u8; usize::try_from(size).unwrap_or(0)];
        // SAFETY: [Category 10 - OOB] `buf` has length `size` as returned by `CryptMsgGetParam`.
        unsafe {
            CryptMsgGetParam(
                msg,
                CMSG_SIGNER_INFO_PARAM,
                0,
                Some(buf.as_mut_ptr().cast()),
                &raw mut size,
            )
        }
        .map_err(|err| UpdaterError::AuthenticodeInvalid(format!("signer info read: {err}")))?;

        if buf.len() < std::mem::size_of::<CMSG_SIGNER_INFO>() {
            return Err(UpdaterError::AuthenticodeInvalid(
                "truncated CMSG_SIGNER_INFO".to_owned(),
            ));
        }

        // SAFETY: [Category 6 - Alignment] `read_unaligned` handles arbitrary alignment and `buf.len()` was checked.
        let signer_info =
            unsafe { std::ptr::read_unaligned(buf.as_ptr().cast::<CMSG_SIGNER_INFO>()) };
        let cert_info = CERT_INFO {
            Issuer: signer_info.Issuer,
            SerialNumber: signer_info.SerialNumber,
            ..CERT_INFO::default()
        };

        // SAFETY: [Category 3 - Dangling Pointer] `buf` remains live, keeping `cert_info` issuer/serial blobs valid.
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
            return Err(UpdaterError::AuthenticodeInvalid(
                "signer certificate not found in PKCS7 store".to_owned(),
            ));
        }

        let mut name_buf = [0_u16; 256];
        // SAFETY: [Category 8 - FFI Boundary] `cert_ctx` is non-null and `name_buf` is a live writable UTF-16 slice.
        let written = unsafe {
            CertGetNameStringW(
                cert_ctx,
                CERT_NAME_SIMPLE_DISPLAY_TYPE,
                0,
                None,
                Some(&mut name_buf),
            )
        };
        // SAFETY: [Category 12 - Double Free] `cert_ctx` was returned by `CertFindCertificateInStore` and is freed once.
        let _freed = unsafe { CertFreeCertificateContext(Some(cert_ctx)) };

        let len = usize::try_from(written.saturating_sub(1))
            .unwrap_or(0)
            .min(name_buf.len());
        let slice = name_buf.get(..len).unwrap_or(&[]);
        Ok(OsString::from_wide(slice).to_string_lossy().into_owned())
    }
}
