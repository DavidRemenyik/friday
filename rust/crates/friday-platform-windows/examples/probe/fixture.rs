use std::thread;
use std::time::Duration;

use windows::Win32::Foundation::{COLORREF, HINSTANCE, HWND, LPARAM, LRESULT, POINT, WPARAM};
use windows::Win32::Graphics::Gdi::{ClientToScreen, CreateSolidBrush, DeleteObject, UpdateWindow};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetFocus, SetFocus};
use windows::Win32::UI::WindowsAndMessaging as w;
use windows::core::{Error, PCWSTR};

use super::{Result, failed};

const CLASS: PCWSTR = windows::core::w!("FridayPlatformProbeFixture");
pub(super) const COLOR: [u8; 4] = [27, 149, 203, 255];

#[derive(Clone, Copy)]
pub(super) enum Kind {
    Color,
    Blank,
    Edit,
    Password,
}

#[derive(Clone, Copy)]
pub(super) struct Target {
    root: usize,
    pub(super) edit: Option<usize>,
    pub(super) point: POINT,
}

impl Target {
    pub(super) fn foreground(self) -> Result<()> {
        // SAFETY: [FFI contract] No buffers; this only reads the current desktop foreground window.
        let foreground = unsafe { w::GetForegroundWindow() };
        if foreground.0.addr() != self.root {
            return Err(failed("fixture is not foreground; input not sent"));
        }
        Ok(())
    }

    pub(super) fn read_edit(self) -> Result<String> {
        let hwnd = HWND(std::ptr::with_exposed_provenance_mut(
            self.edit.ok_or_else(|| failed("fixture has no edit"))?,
        ));
        let mut utf16 = [0; 128];
        // SAFETY: [Buffer bounds] The borrowed buffer gives its length and contains initialized units;
        // run_fixture keeps the same-process EDIT alive and pumping.
        let copied = unsafe { w::GetWindowTextW(hwnd, &mut utf16) };
        let length = usize::try_from(copied).map_err(failed)?;
        let units = utf16
            .get(..length)
            .ok_or_else(|| failed("edit read hit buffer limit"))?;
        String::from_utf16(units).map_err(failed)
    }
}

pub(super) fn run(
    kind: Kind,
    proof: impl FnOnce(Target) -> Result<String> + Send,
) -> Result<String> {
    let class = Class::register()?;
    let window = Window::create(&class)?;
    let mut point = POINT { x: 120, y: 80 };
    let edit = match kind {
        Kind::Color | Kind::Blank => None,
        Kind::Edit | Kind::Password => {
            let style = match kind {
                Kind::Password => w::ES_PASSWORD,
                Kind::Edit => w::ES_AUTOHSCROLL,
                Kind::Color | Kind::Blank => 0,
            };
            let style = u32::try_from(style).map_err(failed)?;
            // SAFETY: [Handle lifetime] The parent and module are live, and class/title are static.
            Some(
                unsafe {
                    w::CreateWindowExW(
                        w::WS_EX_CLIENTEDGE,
                        windows::core::w!("EDIT"),
                        windows::core::w!(""),
                        w::WS_CHILD | w::WS_VISIBLE | w::WINDOW_STYLE(style),
                        30,
                        60,
                        230,
                        28,
                        Some(window.0),
                        None,
                        Some(class.0),
                        None,
                    )
                }
                .map_err(failed)?,
            )
        }
    };
    // SAFETY: [Handle lifetime] window is owned by this thread and visible.
    let _activated = unsafe { w::SetForegroundWindow(window.0) };
    if let Some(edit) = edit {
        // SAFETY: [Handle lifetime] edit is a live child on this thread.
        let _focus = unsafe { SetFocus(Some(edit)) }.is_ok();
        // SAFETY: [FFI contract] Reads this GUI thread's focus; no borrowed buffers.
        if unsafe { GetFocus() } != edit {
            return Err(failed("could not focus edit fixture"));
        }
    }
    // SAFETY: [Buffer bounds] The POINT is a live unique in/out buffer and window is live.
    if !unsafe { ClientToScreen(window.0, &raw mut point) }.as_bool() {
        return Err(failed("fixture client-to-screen conversion"));
    }
    // SAFETY: [Handle lifetime] The synchronous paint only addresses the owned top-level window.
    let _painted = unsafe { UpdateWindow(window.0) };
    let target = Target {
        root: window.0.0.expose_provenance(),
        edit: edit.map(|hwnd| hwnd.0.expose_provenance()),
        point,
    };
    target.foreground()?;
    thread::scope(|scope| {
        let worker = thread::Builder::new()
            .spawn_scoped(scope, move || proof(target))
            .map_err(failed)?;
        while !worker.is_finished() {
            dispatch();
            thread::sleep(Duration::from_millis(5));
        }
        worker.join().map_err(|_| failed("proof worker panicked"))?
    })
}

fn dispatch() {
    let mut msg = w::MSG::default();
    // SAFETY: [Buffer bounds] The current thread owns the queue and msg is a complete output buffer.
    while unsafe { w::PeekMessageW(&raw mut msg, None, 0, 0, w::PM_REMOVE) }.as_bool() {
        // SAFETY: [Buffer lifetime] PeekMessage initialized a live message.
        let _translated = unsafe { w::TranslateMessage(&raw const msg) };
        // SAFETY: [Buffer lifetime] The message and this thread's windows are still live.
        let _dispatched = unsafe { w::DispatchMessageW(&raw const msg) };
    }
}

struct Class(HINSTANCE);

impl Class {
    fn register() -> Result<Self> {
        // SAFETY: [FFI contract] Null requests the still-live executable module.
        let module = unsafe { GetModuleHandleW(None) }.map_err(failed)?.into();
        let [red, green, blue, _] = COLOR;
        // SAFETY: [FFI contract] COLORREF has three color bytes and a zero high byte.
        let brush =
            unsafe { CreateSolidBrush(COLORREF(u32::from_le_bytes([red, green, blue, 0]))) };
        if brush.is_invalid() {
            return Err(failed("create fixture background brush"));
        }
        let class = w::WNDCLASSW {
            hInstance: module,
            lpszClassName: CLASS,
            hbrBackground: brush,
            lpfnWndProc: Some(window_proc),
            ..Default::default()
        };
        // SAFETY: [Buffer lifetime] class stays live through the call; its name and callback are static.
        if unsafe { w::RegisterClassW(&raw const class) } == 0 {
            let error = Error::from_thread();
            // SAFETY: [Ownership] Registration failed, leaving the brush owned by this code.
            let _deleted = unsafe { DeleteObject(brush.into()) };
            return Err(failed(error));
        }
        Ok(Self(module))
    }
}

impl Drop for Class {
    fn drop(&mut self) {
        // SAFETY: [Ownership] The fixture is destroyed first; unregister releases its class brush.
        let _removed = unsafe { w::UnregisterClassW(CLASS, Some(self.0)) }.is_ok();
    }
}

struct Window(HWND);

impl Window {
    fn create(class: &Class) -> Result<Self> {
        // SAFETY: [Handle lifetime] Class is registered in the live module; no custom CREATE payload.
        unsafe {
            w::CreateWindowExW(
                w::WS_EX_TOPMOST,
                CLASS,
                windows::core::w!("FRIDAY platform probe"),
                w::WS_POPUP | w::WS_VISIBLE,
                80,
                80,
                320,
                180,
                None,
                None,
                Some(class.0),
                None,
            )
        }
        .map(Self)
        .map_err(failed)
    }
}

impl Drop for Window {
    fn drop(&mut self) {
        // SAFETY: [Ownership] This is the creating thread; destroying the parent destroys its children.
        let _closed = unsafe { w::DestroyWindow(self.0) }.is_ok();
    }
}

unsafe extern "system" fn window_proc(
    hwnd: HWND,
    message: u32,
    word: WPARAM,
    data: LPARAM,
) -> LRESULT {
    // SAFETY: [FFI contract] This callback forwards the OS-provided message and its payload unchanged.
    unsafe { w::DefWindowProcW(hwnd, message, word, data) }
}
