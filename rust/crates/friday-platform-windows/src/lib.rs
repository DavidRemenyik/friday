#![cfg(target_os = "windows")]

mod display;
mod field;
mod input;
mod screen;
mod talk_key;

pub use field::WindowsField;
pub use input::WindowsInput;
pub use screen::WindowsScreen;
pub use talk_key::WindowsTalkKey;

use friday_platform::PlatformError;
use windows::Win32::Foundation::E_ACCESSDENIED;
use windows::core::Error;

fn win_error(what: &'static str, source: Error) -> PlatformError {
    if source.code() == E_ACCESSDENIED {
        PlatformError::Denied { what }
    } else {
        PlatformError::failed(what, source)
    }
}
