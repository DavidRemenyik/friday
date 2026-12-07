mod driver;
mod gesture;
pub(crate) mod selftest;
mod wake;

pub use driver::drive;
pub use gesture::{Gesture, GestureEvent, Route};
pub use wake::{PhrasePosition, WakeListener, WakeMatch, WakePhrase};
