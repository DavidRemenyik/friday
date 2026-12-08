use std::collections::BTreeSet;
use std::sync::{LazyLock, Mutex, PoisonError};

static VISIBLE_WINDOWS: LazyLock<Mutex<BTreeSet<String>>> =
    LazyLock::new(|| Mutex::new(BTreeSet::new()));

static EXCLUDED_LAYERS: LazyLock<Mutex<BTreeSet<String>>> = LazyLock::new(|| {
    Mutex::new(BTreeSet::from([
        "friday-island".to_owned(),
        "friday-ink".to_owned(),
        "friday-lasso".to_owned(),
    ]))
});

pub fn register_visible_window(title: &str) {
    VISIBLE_WINDOWS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .insert(title.to_owned());
}

pub fn unregister_visible_window(title: &str) {
    VISIBLE_WINDOWS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .remove(title);
}

pub fn is_visible_window(title: &str) -> bool {
    VISIBLE_WINDOWS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .contains(title)
}

pub fn register_excluded_layer(namespace: &str) {
    EXCLUDED_LAYERS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .insert(namespace.to_owned());
}

pub fn excluded_layers() -> Vec<String> {
    EXCLUDED_LAYERS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .iter()
        .cloned()
        .collect()
}
