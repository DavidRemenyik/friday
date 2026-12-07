use std::cell::RefCell;
use std::sync::mpsc::{self, Receiver, Sender, TryRecvError};
use std::thread::{self, JoinHandle};
use std::time::Instant;

use friday_platform::{Listening, PlatformError, TalkKey, TalkKeyEvent};
use windows::Win32::Foundation::{LPARAM, LRESULT, WAIT_FAILED, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Input::KeyboardAndMouse::VK_RCONTROL;
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, HC_ACTION, HHOOK, KBDLLHOOKSTRUCT, LLKHF_UP, MSG, MWMO_INPUTAVAILABLE,
    MsgWaitForMultipleObjectsEx, PM_REMOVE, PeekMessageW, QS_ALLINPUT, SetWindowsHookExW,
    UnhookWindowsHookEx, WH_KEYBOARD_LL, WM_QUIT,
};
use windows::core::Error;

use crate::win_error;

#[derive(Debug, Default)]
pub struct WindowsTalkKey;

impl TalkKey for WindowsTalkKey {
    fn listen(&self, events: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError> {
        let (ready, status) = mpsc::sync_channel(0);
        let (stop, cancelled) = mpsc::channel();
        let worker = thread::Builder::new()
            .name("friday-right-control".to_owned())
            .spawn(move || {
                STATE.with(|slot| {
                    slot.replace(Some(State {
                        held: false,
                        events,
                    }))
                });
                match Hook::install() {
                    Ok(_hook) => {
                        if ready.send(Ok(())).is_ok() {
                            pump(&cancelled);
                        }
                    }
                    Err(error) => {
                        let _destination_gone = ready.send(Err(error)).is_err();
                    }
                }
            })
            .map_err(|error| PlatformError::failed("start talk-key thread", error))?;
        let listener = Listener {
            stop,
            worker: Some(worker),
        };
        status
            .recv()
            .map_err(|error| PlatformError::failed("start talk-key hook", error))??;
        Ok(Box::new(listener))
    }
}

struct Listener {
    stop: Sender<()>,
    worker: Option<JoinHandle<()>>,
}

impl Listening for Listener {}

impl Drop for Listener {
    fn drop(&mut self) {
        let _already_stopped = self.stop.send(()).is_err();
        if let Some(worker) = self.worker.take() {
            let _thread_panicked = worker.join().is_err();
        }
    }
}

struct Hook(HHOOK);

impl Hook {
    fn install() -> Result<Self, PlatformError> {
        // SAFETY: [FFI contract] A null name requests the main module, which remains loaded.
        let module = unsafe { GetModuleHandleW(None) }
            .map_err(|error| win_error("get hook executable module", error))?;
        // SAFETY: [FFI ABI] callback uses HOOKPROC ABI; no DLL injection for WH_KEYBOARD_LL.
        unsafe { SetWindowsHookExW(WH_KEYBOARD_LL, Some(callback), Some(module.into()), 0) }
            .map(Self)
            .map_err(|error| win_error("install talk-key hook", error))
    }
}

impl Drop for Hook {
    fn drop(&mut self) {
        // SAFETY: [Ownership] The hook was installed by this guard on the current thread.
        let _already_unhooked = unsafe { UnhookWindowsHookEx(self.0) }.is_err();
    }
}

fn pump(stop: &Receiver<()>) {
    let mut message = MSG::default();
    while stop.try_recv() == Err(TryRecvError::Empty) {
        // SAFETY: [Buffer layout] The call writes one MSG and dispatches incoming sent hook messages.
        let pending = unsafe { PeekMessageW(&raw mut message, None, 0, 0, PM_REMOVE) };
        if pending.as_bool() {
            if message.message == WM_QUIT {
                break;
            }
        } else {
            // SAFETY: [FFI contract] No borrowed handle array; the timeout bounds cancellation latency.
            if unsafe { MsgWaitForMultipleObjectsEx(None, 100, QS_ALLINPUT, MWMO_INPUTAVAILABLE) }
                == WAIT_FAILED
            {
                let _error = Error::from_thread();
                break;
            }
        }
    }
}

thread_local! {
    static STATE: RefCell<Option<State>> = const { RefCell::new(None) };
}

struct State {
    held: bool,
    events: Sender<TalkKeyEvent>,
}

impl State {
    fn observe(&mut self, key: &KBDLLHOOKSTRUCT) {
        let released = key.flags.0 & LLKHF_UP.0 != 0;
        // AltGr may produce synthetic left Ctrl; only the distinct right Ctrl VK changes held.
        let event = match (key.vkCode == u32::from(VK_RCONTROL.0), released, self.held) {
            (true, false, false) => {
                self.held = true;
                TalkKeyEvent::Down(Instant::now())
            }
            (true, true, true) => {
                self.held = false;
                TalkKeyEvent::Up(Instant::now())
            }
            (false, false, true) => TalkKeyEvent::OtherKey(Instant::now()),
            _ => return,
        };
        let _unsubscribed = self.events.send(event).is_err();
    }
}

unsafe extern "system" fn callback(code: i32, word: WPARAM, data: LPARAM) -> LRESULT {
    if u32::try_from(code) == Ok(HC_ACTION) {
        let ptr = std::ptr::with_exposed_provenance::<KBDLLHOOKSTRUCT>(usize::from_ne_bytes(
            data.0.to_ne_bytes(),
        ));
        // SAFETY: [Pointer lifetime] For HC_ACTION, Windows passes an aligned KBDLLHOOKSTRUCT
        // valid for this callback. No reference is kept outside it.
        let key = unsafe { &*ptr };
        STATE.with(|slot| {
            if let Ok(mut state) = slot.try_borrow_mut() {
                if let Some(state) = state.as_mut() {
                    state.observe(key);
                }
            }
        });
    }
    // SAFETY: [FFI contract] Forward the original OS parameters unchanged for every event.
    unsafe { CallNextHookEx(None, code, word, data) }
}
