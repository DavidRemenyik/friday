mod fixture;
mod geometry;
mod overlay;
mod window;

use friday_core::selftest::Registry;

pub(crate) fn register(registry: &mut Registry) {
    registry.register("overlay", |_| Box::pin(async { overlay::run() }));
}
