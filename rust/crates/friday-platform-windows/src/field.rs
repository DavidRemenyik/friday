use std::thread;

use friday_platform::{CharRange, FieldText, Key, PlatformError, Rect, TextField, WriteMode};
use windows::Win32::Foundation::{E_NOINTERFACE, E_POINTER, S_OK};
use windows::Win32::System::Com::{
    CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoUninitialize,
};
use windows::Win32::UI::Accessibility as a;
use windows::core::{BSTR, Error, HRESULT, Interface};

use crate::{input, win_error};

#[derive(Debug, Default)]
pub struct WindowsField;

impl TextField for WindowsField {
    fn focused(&self) -> Result<Option<FieldText>, PlatformError> {
        with_automation(|automation| {
            let Some(field) = focused_edit(automation)? else {
                return Ok(None);
            };
            // SAFETY: [COM lifetime] The element proxy and apartment remain live on this thread.
            let pid = unsafe { field.element.CurrentProcessId() }.map_err(field_error)?;
            // SAFETY: [COM lifetime] The returned rectangle is an owned value in physical pixels.
            let rect = unsafe { field.element.CurrentBoundingRectangle() }.map_err(field_error)?;
            let (text, selection) = if field.secure {
                (String::new(), CharRange { start: 0, len: 0 })
            } else {
                read_text(&field.element)?
            };
            Ok(Some(FieldText {
                app: format!("pid:{pid}"),
                text,
                selection,
                bounds: (rect.left < rect.right && rect.top < rect.bottom).then(|| Rect {
                    x: f64::from(rect.left),
                    y: f64::from(rect.top),
                    width: f64::from(rect.right) - f64::from(rect.left),
                    height: f64::from(rect.bottom) - f64::from(rect.top),
                }),
                secure: field.secure,
            }))
        })
    }

    fn write(&self, text: &str, mode: WriteMode) -> Result<(), PlatformError> {
        with_automation(|automation| {
            let field = focused_edit(automation)?.ok_or_else(|| {
                PlatformError::unsupported("write focused field", "no focused edit control")
            })?;
            if field.secure {
                return Err(PlatformError::Denied {
                    what: "write secure field",
                });
            }
            let value: Option<a::IUIAutomationValuePattern> =
                pattern(&field.element, a::UIA_ValuePatternId)?;
            if let Some(value) = &value {
                // SAFETY: [COM lifetime] The value belongs to the non-password element in this apartment.
                if unsafe { value.CurrentIsReadOnly() }
                    .map_err(field_error)?
                    .as_bool()
                {
                    return Err(PlatformError::Denied {
                        what: "write read-only field",
                    });
                }
            }
            let current = focused_edit(automation)?.ok_or_else(|| {
                PlatformError::unsupported("write focused field", "focus changed")
            })?;
            // SAFETY: [COM lifetime] The two live proxies are valid in this same apartment.
            let same = unsafe { automation.CompareElements(&field.element, &current.element) }
                .map_err(field_error)?;
            if !same.as_bool() || current.secure {
                return Err(PlatformError::Denied {
                    what: "write field after focus changed",
                });
            }
            match (mode, value) {
                (WriteMode::ReplaceAll, Some(value)) => {
                    let text = BSTR::from(text);
                    // SAFETY: [Buffer lifetime] The live value proxy borrows the BSTR for this call.
                    unsafe { value.SetValue(&text) }.map_err(field_error)
                }
                (WriteMode::ReplaceAll, None) => {
                    input::hotkey(&[Key::Control, Key::Char('a')])?;
                    if text.is_empty() {
                        input::hotkey(&[Key::Backspace])
                    } else {
                        input::type_text(text)
                    }
                }
                (WriteMode::Insert, _) => input::type_text(text),
            }
        })
    }
}

fn field_error(error: Error) -> PlatformError {
    win_error("access focused UI Automation field", error)
}

struct Apartment;

impl Apartment {
    fn enter() -> Result<Self, PlatformError> {
        // SAFETY: [Ownership] Fresh worker initializes COM with the required null reserved argument.
        unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) }
            .ok()
            .map_err(field_error)?;
        Ok(Self)
    }
}

impl Drop for Apartment {
    fn drop(&mut self) {
        // SAFETY: [Ownership] This private guard balances one successful COM init on the worker.
        unsafe { CoUninitialize() };
    }
}

fn with_automation<T: Send>(
    work: impl FnOnce(&a::IUIAutomation) -> Result<T, PlatformError> + Send,
) -> Result<T, PlatformError> {
    thread::scope(|scope| {
        thread::Builder::new()
            .name("friday-uia".to_owned())
            .spawn_scoped(scope, move || {
                let _apartment = Apartment::enter()?;
                let class = a::CUIAutomation;
                // SAFETY: [COM lifetime] This thread initialized COM; class is live, no aggregation.
                let automation =
                    unsafe { CoCreateInstance(&raw const class, None, CLSCTX_INPROC_SERVER) }
                        .map_err(field_error)?;
                work(&automation)
            })
            .map_err(|error| PlatformError::failed("start UI Automation worker", error))?
            .join()
            .map_err(|_| PlatformError::failed("UI Automation worker", "worker panicked"))?
    })
}

struct Edit {
    element: a::IUIAutomationElement,
    secure: bool,
}

fn focused_edit(automation: &a::IUIAutomation) -> Result<Option<Edit>, PlatformError> {
    // SAFETY: [COM lifetime] The client belongs to the current worker apartment.
    let element = match unsafe { automation.GetFocusedElement() } {
        Ok(element) => element,
        Err(error) if matches!(error.code(), E_POINTER | S_OK) => return Ok(None),
        Err(error) => return Err(field_error(error)),
    };
    // SAFETY: [COM lifetime] Query the privacy property before querying any text-bearing pattern.
    let secure = unsafe { element.CurrentIsPassword() }
        .map_err(field_error)?
        .as_bool();
    // SAFETY: [COM lifetime] The element proxy is valid in this apartment.
    let kind = unsafe { element.CurrentControlType() }.map_err(field_error)?;
    Ok((secure || kind == a::UIA_EditControlTypeId).then_some(Edit { element, secure }))
}

fn pattern<T: Interface>(
    element: &a::IUIAutomationElement,
    id: a::UIA_PATTERN_ID,
) -> Result<Option<T>, PlatformError> {
    // SAFETY: [COM ABI] windows-rs passes T's IID and owns the returned proxy.
    match unsafe { element.GetCurrentPatternAs(id) } {
        Ok(pattern) => Ok(Some(pattern)),
        // windows-rs represents a successful null interface as Err with HRESULT S_OK.
        Err(error)
            if matches!(error.code(), E_NOINTERFACE | E_POINTER | S_OK)
                || error.code()
                    == HRESULT(i32::from_ne_bytes(a::UIA_E_NOTSUPPORTED.to_ne_bytes())) =>
        {
            Ok(None)
        }
        Err(error) => Err(field_error(error)),
    }
}

fn read_text(element: &a::IUIAutomationElement) -> Result<(String, CharRange), PlatformError> {
    if let Some(text) = pattern::<a::IUIAutomationTextPattern>(element, a::UIA_TextPatternId)? {
        // SAFETY: [COM lifetime] The provider returns a separately owned range in this apartment.
        let document = unsafe { text.DocumentRange() }.map_err(field_error)?;
        let content = range_text(&document)?;
        let range = selection(&text, &document, content.chars().count())?;
        return Ok((content, range));
    }
    let value: a::IUIAutomationValuePattern =
        pattern(element, a::UIA_ValuePatternId)?.ok_or_else(|| {
            PlatformError::unsupported(
                "read focused edit",
                "provider exposes neither ValuePattern nor TextPattern",
            )
        })?;
    // SAFETY: [COM lifetime] The proxy was obtained from an element already checked for passwords.
    let text = unsafe { value.CurrentValue() }
        .map_err(field_error)?
        .to_string();
    let range =
        crate::field_sel::edit_selection(element, &text).unwrap_or(CharRange { start: 0, len: 0 });
    Ok((text, range))
}

fn range_text(range: &a::IUIAutomationTextRange) -> Result<String, PlatformError> {
    // SAFETY: [COM lifetime] The proxy is live and -1 asks for the entire range.
    unsafe { range.GetText(-1) }
        .map(|text| text.to_string())
        .map_err(field_error)
}

fn selection(
    text: &a::IUIAutomationTextPattern,
    document: &a::IUIAutomationTextRange,
    document_len: usize,
) -> Result<CharRange, PlatformError> {
    // SAFETY: [COM lifetime] The pattern is live in this apartment.
    let ranges = match unsafe { text.GetSelection() } {
        Ok(ranges) => ranges,
        Err(error) if matches!(error.code(), E_POINTER | S_OK) => {
            return Ok(CharRange { start: 0, len: 0 });
        }
        Err(error) => return Err(field_error(error)),
    };
    // SAFETY: [COM lifetime] The array resides in this apartment.
    let count = unsafe { ranges.Length() }.map_err(field_error)?;
    if count == 0 {
        return Ok(CharRange { start: 0, len: 0 });
    }
    // SAFETY: [Bounds] Nonempty array; the first selection is representable in the contract.
    let selected = unsafe { ranges.GetElement(0) }.map_err(field_error)?;
    // SAFETY: [COM lifetime] Clone makes an independent range to shorten to the prefix.
    let prefix = unsafe { document.Clone() }.map_err(field_error)?;
    // SAFETY: [COM lifetime] Both ranges belong to the same TextPattern and apartment.
    unsafe {
        prefix.MoveEndpointByRange(
            a::TextPatternRangeEndpoint_End,
            &selected,
            a::TextPatternRangeEndpoint_Start,
        )
    }
    .map_err(field_error)?;
    let start = range_text(&prefix)?.chars().count().min(document_len);
    let len = range_text(&selected)?
        .chars()
        .count()
        .min(document_len - start);
    Ok(CharRange { start, len })
}
