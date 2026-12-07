use std::ffi::OsStr;
use std::io;
use std::os::windows::ffi::OsStrExt as _;
use std::path::Path;

use scopeguard::guard;
use windows::Win32::Foundation::{CloseHandle, ERROR_SUCCESS, HANDLE, HLOCAL, LocalFree};
use windows::Win32::Security::Authorization::{
    ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW,
    GetNamedSecurityInfoW, SDDL_REVISION_1, SE_FILE_OBJECT, SetNamedSecurityInfoW,
};
use windows::Win32::Security::{
    ACCESS_ALLOWED_ACE, ACE_HEADER, ACL, ACL_SIZE_INFORMATION, AclSizeInformation,
    DACL_SECURITY_INFORMATION, GetAce, GetAclInformation, GetSecurityDescriptorControl,
    GetSecurityDescriptorDacl, GetTokenInformation, PROTECTED_DACL_SECURITY_INFORMATION,
    PSECURITY_DESCRIPTOR, PSID, SE_DACL_PROTECTED, TOKEN_QUERY, TOKEN_USER, TokenUser,
};
use windows::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};
use windows::core::{BOOL, PCWSTR, PWSTR};

const ACCESS_ALLOWED_ACE_TYPE: u8 = 0;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WindowsDaclInfo {
    pub dacl_protected: bool,
    pub trustee_sids: Vec<String>,
}

pub fn current_user_sid() -> io::Result<String> {
    let mut token = HANDLE::default();
    // SAFETY: [Category 8 — FFI] `GetCurrentProcess` returns the current process pseudo-handle.
    let process = unsafe { GetCurrentProcess() };
    // SAFETY: [Category 8 — FFI] `token` is a valid aligned out-pointer for `OpenProcessToken`.
    unsafe { OpenProcessToken(process, TOKEN_QUERY, &raw mut token) }.map_err(win_err)?;
    let _close = guard(token, |handle| {
        // SAFETY: [Category 12 — Resource] `handle` was opened by `OpenProcessToken` above.
        let _closed = unsafe { CloseHandle(handle) };
    });

    let mut needed: u32 = 0;
    // SAFETY: [Category 8 — FFI] Passing `None` buffer queries the required byte length into `needed`.
    let _size_query = unsafe { GetTokenInformation(token, TokenUser, None, 0, &raw mut needed) };
    if needed == 0 {
        return Err(io::Error::other("GetTokenInformation returned zero length"));
    }

    let word_len = usize::try_from(needed)
        .map_err(|_| io::Error::other("token buffer size overflow"))?
        .div_ceil(std::mem::size_of::<usize>());
    let mut buf: Vec<usize> = vec![0; word_len];
    let byte_len = u32::try_from(buf.len().saturating_mul(std::mem::size_of::<usize>()))
        .map_err(|_| io::Error::other("token buffer too large"))?;

    // SAFETY: [Category 6, 8 — Alignment & FFI] `buf` is usize-aligned (>= align_of::<TOKEN_USER>())
    // and `byte_len` equals its exact allocated byte capacity.
    unsafe {
        GetTokenInformation(
            token,
            TokenUser,
            Some(buf.as_mut_ptr().cast()),
            byte_len,
            &raw mut needed,
        )
    }
    .map_err(win_err)?;

    // SAFETY: [Category 4, 6 — Initialized & Alignment] `GetTokenInformation(TokenUser)` succeeded
    // and wrote a valid `TOKEN_USER` header at the start of the aligned `buf`.
    let user = unsafe { &*buf.as_ptr().cast::<TOKEN_USER>() };
    sid_to_string(user.User.Sid)
}

pub(super) fn restrict_to_current_user(path: &Path) -> io::Result<()> {
    let sid = current_user_sid()?;
    let sddl = encode_wide(OsStr::new(&format!("D:P(A;;FA;;;{sid})")));
    let mut sd = PSECURITY_DESCRIPTOR::default();

    // SAFETY: [Category 8 — FFI] `sddl` is NUL-terminated UTF-16 and `sd` is a valid out-pointer.
    unsafe {
        ConvertStringSecurityDescriptorToSecurityDescriptorW(
            PCWSTR(sddl.as_ptr()),
            SDDL_REVISION_1,
            &raw mut sd,
            None,
        )
    }
    .map_err(win_err)?;
    let _free_sd = guard(sd, |descriptor| {
        // SAFETY: [Category 12 — Resource] `descriptor.0` was allocated by `ConvertStringSecurityDescriptorToSecurityDescriptorW`.
        let _freed = unsafe { LocalFree(Some(HLOCAL(descriptor.0))) };
    });

    let mut present = BOOL(0);
    let mut defaulted = BOOL(0);
    let mut dacl: *mut ACL = std::ptr::null_mut();
    // SAFETY: [Category 8 — FFI] `sd` is a valid security descriptor owned until `_free_sd` drops.
    unsafe { GetSecurityDescriptorDacl(sd, &raw mut present, &raw mut dacl, &raw mut defaulted) }
        .map_err(win_err)?;
    if !present.as_bool() || dacl.is_null() {
        return Err(io::Error::other("SDDL descriptor did not produce a DACL"));
    }

    let wide_path = encode_wide(path.as_os_str());
    let flags = DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION;
    // SAFETY: [Category 8 — FFI] `wide_path` is NUL-terminated UTF-16 and `dacl` points inside `sd`.
    let status = unsafe {
        SetNamedSecurityInfoW(
            PCWSTR(wide_path.as_ptr()),
            SE_FILE_OBJECT,
            flags,
            None,
            None,
            Some(dacl.cast_const()),
            None,
        )
    };
    if status != ERROR_SUCCESS {
        return Err(win32_status_err(status.0));
    }
    Ok(())
}

pub fn inspect_owner_only_dacl(path: &Path) -> io::Result<WindowsDaclInfo> {
    let wide_path = encode_wide(path.as_os_str());
    let mut dacl: *mut ACL = std::ptr::null_mut();
    let mut sd = PSECURITY_DESCRIPTOR::default();

    // SAFETY: [Category 8 — FFI] `wide_path` is NUL-terminated UTF-16; `dacl` and `sd` are valid out-pointers.
    let status = unsafe {
        GetNamedSecurityInfoW(
            PCWSTR(wide_path.as_ptr()),
            SE_FILE_OBJECT,
            DACL_SECURITY_INFORMATION,
            None,
            None,
            Some(&raw mut dacl),
            None,
            &raw mut sd,
        )
    };
    if status != ERROR_SUCCESS {
        return Err(win32_status_err(status.0));
    }
    let _free_sd = guard(sd, |descriptor| {
        // SAFETY: [Category 12 — Resource] `descriptor.0` was allocated by `GetNamedSecurityInfoW`.
        let _freed = unsafe { LocalFree(Some(HLOCAL(descriptor.0))) };
    });

    let mut control: u16 = 0;
    let mut revision: u32 = 0;
    // SAFETY: [Category 8 — FFI] `sd` is valid until `_free_sd` drops; out-pointers are aligned.
    unsafe { GetSecurityDescriptorControl(sd, &raw mut control, &raw mut revision) }
        .map_err(win_err)?;
    let dacl_protected = (control & SE_DACL_PROTECTED.0) != 0;

    if dacl.is_null() {
        return Ok(WindowsDaclInfo {
            dacl_protected,
            trustee_sids: Vec::new(),
        });
    }

    let mut size_info = ACL_SIZE_INFORMATION::default();
    let info_len = u32::try_from(std::mem::size_of::<ACL_SIZE_INFORMATION>())
        .map_err(|_| io::Error::other("ACL_SIZE_INFORMATION size overflow"))?;
    // SAFETY: [Category 8 — FFI] `dacl` is non-null and valid inside `sd`; `size_info` matches `info_len`.
    unsafe {
        GetAclInformation(
            dacl.cast_const(),
            (&raw mut size_info).cast(),
            info_len,
            AclSizeInformation,
        )
    }
    .map_err(win_err)?;

    let mut trustee_sids = Vec::with_capacity(usize::try_from(size_info.AceCount).unwrap_or(0));
    for idx in 0..size_info.AceCount {
        let mut ace_ptr: *mut core::ffi::c_void = std::ptr::null_mut();
        // SAFETY: [Category 8 — FFI] `idx < size_info.AceCount` and `dacl` is valid inside `sd`.
        unsafe { GetAce(dacl.cast_const(), idx, &raw mut ace_ptr) }.map_err(win_err)?;
        if ace_ptr.is_null() {
            return Err(io::Error::other("GetAce returned null pointer"));
        }
        // SAFETY: [Category 4, 6 — Valid & Alignment] Every ACE begins with an aligned `ACE_HEADER`.
        let header = unsafe { &*ace_ptr.cast::<ACE_HEADER>() };
        if header.AceType != ACCESS_ALLOWED_ACE_TYPE {
            return Err(io::Error::other(format!(
                "unexpected ACE type {}",
                header.AceType
            )));
        }
        // SAFETY: [Category 4, 6 — Valid & Alignment] `AceType == ACCESS_ALLOWED_ACE_TYPE` guarantees
        // the ACE layout is `ACCESS_ALLOWED_ACE` with an inline SID beginning at `SidStart`.
        let ace = unsafe { &*ace_ptr.cast::<ACCESS_ALLOWED_ACE>() };
        let sid_ptr = PSID((&raw const ace.SidStart).cast_mut().cast());
        trustee_sids.push(sid_to_string(sid_ptr)?);
    }

    Ok(WindowsDaclInfo {
        dacl_protected,
        trustee_sids,
    })
}

fn sid_to_string(sid: PSID) -> io::Result<String> {
    let mut wide = PWSTR::null();
    // SAFETY: [Category 8 — FFI] `sid` is a valid Win32 SID pointer and `wide` is an out-pointer.
    unsafe { ConvertSidToStringSidW(sid, &raw mut wide) }.map_err(win_err)?;
    let _free_sid = guard(wide, |ptr| {
        // SAFETY: [Category 12 — Resource] `ptr.0` was allocated by `ConvertSidToStringSidW`.
        let _freed = unsafe { LocalFree(Some(HLOCAL(ptr.0.cast()))) };
    });
    // SAFETY: [Category 8 — FFI] `ConvertSidToStringSidW` returns a NUL-terminated UTF-16 string.
    unsafe { wide.to_string() }.map_err(|err| io::Error::other(err.to_string()))
}

fn encode_wide(value: &OsStr) -> Vec<u16> {
    value.encode_wide().chain(std::iter::once(0)).collect()
}

fn win_err(err: windows::core::Error) -> io::Error {
    io::Error::other(err)
}

fn win32_status_err(code: u32) -> io::Error {
    match i32::try_from(code) {
        Ok(raw) => io::Error::from_raw_os_error(raw),
        Err(_) => io::Error::other(format!("Win32 error {code}")),
    }
}
