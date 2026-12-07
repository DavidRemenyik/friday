#[cfg(windows)]
pub(crate) fn attach_parent() {
    use windows_sys::Win32::System::Console::{ATTACH_PARENT_PROCESS, AttachConsole};

    // SAFETY: [Category 8 - FFI boundary] AttachConsole takes the integer constant
    // ATTACH_PARENT_PROCESS with no pointer operands and returns 0 harmlessly when
    // no parent console exists or output is already redirected.
    let _attached = unsafe { AttachConsole(ATTACH_PARENT_PROCESS) };
}

#[cfg(not(windows))]
pub(crate) fn attach_parent() {}
