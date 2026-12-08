use std::time::Duration;

use friday_platform::Display;
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

#[derive(Debug, Clone)]
pub(crate) struct OverlaySpec {
    pub(crate) label: String,
    pub(crate) title: String,
    pub(crate) url: String,
    pub(crate) namespace: String,
    pub(crate) display: Display,
}

pub(crate) fn open_overlay_window(
    app: &AppHandle,
    spec: &OverlaySpec,
) -> Result<WebviewWindow, String> {
    let (tx, rx) = std::sync::mpsc::channel();
    let handle = app.clone();
    let owned = spec.clone();
    app.run_on_main_thread(move || {
        let _sent = tx.send(build_overlay_window(&handle, &owned));
    })
    .map_err(|err| format!("schedule overlay open: {err}"))?;
    rx.recv().map_err(|err| format!("receive overlay: {err}"))?
}

fn build_overlay_window(app: &AppHandle, spec: &OverlaySpec) -> Result<WebviewWindow, String> {
    if let Some(existing) = app.get_webview_window(&spec.label) {
        return Ok(existing);
    }
    let builder = WebviewWindowBuilder::new(
        app,
        spec.label.as_str(),
        WebviewUrl::App(spec.url.as_str().into()),
    )
    .title(&spec.title)
    .inner_size(spec.display.bounds.width, spec.display.bounds.height)
    .position(spec.display.bounds.x, spec.display.bounds.y)
    .decorations(false)
    .shadow(false)
    .resizable(false)
    .always_on_top(true)
    .skip_taskbar(true)
    .focused(false)
    .focusable(false)
    .visible(false);
    #[cfg(not(target_os = "macos"))]
    let builder = {
        let builder = builder.transparent(true);
        if let Some(dir) = crate::island::webview_data_dir() {
            builder.data_directory(dir)
        } else {
            builder
        }
    };
    let window = builder
        .build()
        .map_err(|err| format!("build overlay '{}': {err}", spec.label))?;
    place_fullscreen_clickthrough(&window, &spec.namespace, &spec.display)?;
    window
        .show()
        .map_err(|err| format!("show overlay '{}': {err}", spec.label))?;
    Ok(window)
}

fn place_fullscreen_clickthrough(
    window: &WebviewWindow,
    namespace: &str,
    display: &Display,
) -> Result<(), String> {
    #[cfg(target_os = "linux")]
    {
        use gtk::cairo::Region;
        use gtk::prelude::WidgetExt;
        use gtk_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
        friday_platform_linux::capture_visibility::register_excluded_layer(namespace);
        let gtk_window = window
            .gtk_window()
            .map_err(|err| format!("gtk_window: {err}"))?;
        if gtk_layer_shell::is_supported() {
            gtk_window.init_layer_shell();
            gtk_window.set_layer(Layer::Overlay);
            gtk_window.set_namespace(namespace);
            gtk_window.set_keyboard_mode(KeyboardMode::None);
            gtk_window.set_exclusive_zone(-1);
            for edge in [Edge::Top, Edge::Bottom, Edge::Left, Edge::Right] {
                gtk_window.set_anchor(edge, true);
            }
        }
        gtk_window.input_shape_combine_region(Some(&Region::create()));
        let _ = display;
        Ok(())
    }
    #[cfg(not(target_os = "linux"))]
    {
        let _ = namespace;
        window
            .set_position(tauri::PhysicalPosition::new(
                display.bounds.x,
                display.bounds.y,
            ))
            .map_err(|err| format!("overlay set_position: {err}"))?;
        window
            .set_size(tauri::PhysicalSize::new(
                display.bounds.width,
                display.bounds.height,
            ))
            .map_err(|err| format!("overlay set_size: {err}"))?;
        window
            .set_ignore_cursor_events(true)
            .map_err(|err| format!("overlay click-through: {err}"))?;
        Ok(())
    }
}

pub(crate) fn close_on_main(app: &AppHandle, window: &WebviewWindow) {
    let (tx, rx) = std::sync::mpsc::channel();
    let target = window.clone();
    if app
        .run_on_main_thread(move || {
            let _closed = target.close();
            let _sent = tx.send(());
        })
        .is_ok()
    {
        let _done = rx.recv_timeout(Duration::from_secs(2));
    }
}
