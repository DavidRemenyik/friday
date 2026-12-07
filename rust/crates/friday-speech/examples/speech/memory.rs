use std::io;

#[cfg(target_os = "linux")]
pub(super) fn peak_kib() -> io::Result<usize> {
    let status = std::fs::read_to_string("/proc/self/status")?;
    status
        .lines()
        .find_map(|line| line.strip_prefix("VmHWM:"))
        .and_then(|line| line.split_whitespace().next())
        .and_then(|size| size.parse().ok())
        .ok_or_else(|| io::Error::other("VmHWM not reported"))
}

#[cfg(windows)]
pub(super) fn peak_kib() -> io::Result<usize> {
    use windows_sys::Win32::System::{
        ProcessStatus::{K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS},
        Threading::GetCurrentProcess,
    };

    let size = u32::try_from(size_of::<PROCESS_MEMORY_COUNTERS>()).map_err(io::Error::other)?;
    let mut counters = PROCESS_MEMORY_COUNTERS {
        cb: size,
        ..PROCESS_MEMORY_COUNTERS::default()
    };
    // SAFETY: this no-argument call returns a borrowed pseudo-handle for this process.
    let process = unsafe { GetCurrentProcess() };
    // SAFETY: `process` is valid for this query and `counters` is writable for exactly `size` bytes.
    let success = unsafe { K32GetProcessMemoryInfo(process, &raw mut counters, size) };
    if success == 0 {
        Err(io::Error::last_os_error())
    } else {
        Ok(counters.PeakWorkingSetSize / 1024)
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
pub(super) fn peak_kib() -> io::Result<usize> {
    Err(io::Error::new(
        io::ErrorKind::Unsupported,
        "peak RSS proof is only measured on Linux and Windows",
    ))
}
