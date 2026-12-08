use friday_platform::CharRange;
use windows::Win32::Foundation::{LPARAM, WPARAM};
use windows::Win32::UI::Accessibility as a;
use windows::Win32::UI::WindowsAndMessaging::{
    GetClassNameW, SMTO_ABORTIFHUNG, SendMessageTimeoutW,
};

const EM_GETSEL: u32 = 0x00B0;

pub(crate) fn edit_selection(element: &a::IUIAutomationElement, text: &str) -> Option<CharRange> {
    // SAFETY: [COM lifetime] The element proxy is live in this apartment.
    let hwnd = unsafe { element.CurrentNativeWindowHandle() }.ok()?;
    if hwnd.is_invalid() {
        return None;
    }
    let mut class_buf = [0u16; 64];
    // SAFETY: [Buffer lifetime] class_buf is a valid writable UTF-16 slice for the Win32 call.
    let len = unsafe { GetClassNameW(hwnd, &mut class_buf) };
    if len <= 0 {
        return None;
    }
    let slice = class_buf.get(..usize::try_from(len).ok()?)?;
    if !String::from_utf16_lossy(slice)
        .to_ascii_lowercase()
        .contains("edit")
    {
        return None;
    }
    let (mut start_u16, mut end_u16) = (0u32, 0u32);
    // SAFETY: [Buffer lifetime] start_u16 and end_u16 stay live for the synchronous SendMessageTimeoutW call.
    let ok = unsafe {
        SendMessageTimeoutW(
            hwnd,
            EM_GETSEL,
            WPARAM(&raw mut start_u16 as usize),
            LPARAM(&raw mut end_u16 as isize),
            SMTO_ABORTIFHUNG,
            500,
            None,
        )
    };
    if ok.0 == 0 {
        return None;
    }
    Some(utf16_range_to_chars(text, start_u16, end_u16))
}

fn utf16_range_to_chars(text: &str, start_u16: u32, end_u16: u32) -> CharRange {
    let (mut u16_pos, mut char_start, mut char_end) = (0u32, None, None);
    for (idx, ch) in text.chars().enumerate() {
        if char_start.is_none() && u16_pos >= start_u16 {
            char_start = Some(idx);
        }
        if char_end.is_none() && u16_pos >= end_u16 {
            char_end = Some(idx);
            break;
        }
        u16_pos = u16_pos.saturating_add(u32::try_from(ch.len_utf16()).unwrap_or(1));
    }
    let total = text.chars().count();
    let start = char_start.unwrap_or(total);
    let end = char_end.unwrap_or(total).max(start);
    CharRange {
        start,
        len: end - start,
    }
}
