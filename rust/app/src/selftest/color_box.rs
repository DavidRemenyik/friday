use tauri::http::{Response, header::CONTENT_TYPE};
use tauri::{AppHandle, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

use crate::overlay_window::close_on_main;

pub(super) const BOX_SCHEME: &str = "fridaybox";

#[derive(Debug, Clone)]
pub(super) struct BoxWindowSpec {
    pub(super) label: String,
    pub(super) title: String,
    pub(super) hex: String,
    pub(super) x: f64,
    pub(super) y: f64,
    pub(super) width: f64,
    pub(super) height: f64,
    pub(super) always_on_top: bool,
    #[cfg_attr(
        not(target_os = "linux"),
        expect(dead_code, reason = "Wayland layer-shell namespace is Linux-only")
    )]
    pub(super) layer_namespace: Option<String>,
    #[cfg_attr(
        not(any(target_os = "linux", windows)),
        expect(dead_code, reason = "capture visibility hooks are Linux/Windows-only")
    )]
    pub(super) capture_visible: bool,
}

pub(super) fn handle_box_request(request: &tauri::http::Request<Vec<u8>>) -> Response<Vec<u8>> {
    let raw = request.uri().path().trim_start_matches('/');
    let hex: String = raw
        .chars()
        .filter(char::is_ascii_hexdigit)
        .take(6)
        .collect();
    let color = if hex.len() == 6 {
        hex
    } else {
        "10141f".to_owned()
    };
    let body = format!(
        "<!doctype html><html><head><style>html,body{{margin:0;width:100%;height:100%;overflow:hidden;background:#{color};}}</style></head><body></body></html>"
    );
    Response::builder()
        .status(200)
        .header(CONTENT_TYPE, "text/html; charset=utf-8")
        .body(body.into_bytes())
        .unwrap_or_else(|_| Response::new(Vec::new()))
}

pub(super) fn open_box_window(
    app: &AppHandle,
    spec: &BoxWindowSpec,
) -> Result<WebviewWindow, String> {
    let (tx, rx) = std::sync::mpsc::channel();
    let handle = app.clone();
    let owned = spec.clone();
    app.run_on_main_thread(move || {
        let _sent = tx.send(build_box_window(&handle, &owned));
    })
    .map_err(|err| format!("schedule box window: {err}"))?;
    let window = rx
        .recv()
        .map_err(|err| format!("receive box window: {err}"))??;
    #[cfg(windows)]
    if let Err(err) = register_windows_capture_visibility(&window, spec) {
        close_on_main(app, &window);
        return Err(err);
    }
    Ok(window)
}

#[cfg(windows)]
fn register_windows_capture_visibility(
    window: &WebviewWindow,
    spec: &BoxWindowSpec,
) -> Result<(), String> {
    let hwnd = window.hwnd().map_err(|err| format!("box hwnd: {err}"))?;
    if spec.capture_visible {
        friday_platform_windows::capture_visibility::register_visible_window(hwnd.0 as isize);
    } else {
        let _excluded = friday_platform_windows::capture_visibility::set_window_capture_excluded(
            hwnd.0 as isize,
            true,
        );
    }
    Ok(())
}

fn build_box_window(app: &AppHandle, spec: &BoxWindowSpec) -> Result<WebviewWindow, String> {
    #[cfg(windows)]
    let uri = format!("http://{BOX_SCHEME}.localhost/{}", spec.hex);
    #[cfg(not(windows))]
    let uri = format!("{BOX_SCHEME}://localhost/{}", spec.hex);
    let url = uri
        .parse()
        .map_err(|err| format!("invalid box url '{uri}': {err}"))?;
    let (r, g, b) = parse_hex_rgb(&spec.hex);
    let builder = WebviewWindowBuilder::new(app, &spec.label, WebviewUrl::CustomProtocol(url))
        .title(&spec.title)
        .inner_size(spec.width, spec.height)
        .position(spec.x, spec.y)
        .decorations(false)
        .shadow(false)
        .resizable(false)
        .always_on_top(spec.always_on_top)
        .skip_taskbar(true)
        .focused(false)
        .focusable(false)
        .background_color(tauri::window::Color(r, g, b, 255))
        .visible(false);
    #[cfg(not(target_os = "macos"))]
    let builder = if let Some(dir) = crate::island::webview_data_dir() {
        builder.data_directory(dir)
    } else {
        builder
    };
    let window = builder
        .build()
        .map_err(|err| format!("build box '{}': {err}", spec.label))?;

    configure_platform_box(&window, spec)?;
    window
        .show()
        .map_err(|err| format!("show box '{}': {err}", spec.label))?;
    Ok(window)
}

fn parse_hex_rgb(hex: &str) -> (u8, u8, u8) {
    let parse = |range: std::ops::Range<usize>| {
        hex.get(range)
            .and_then(|s| u8::from_str_radix(s, 16).ok())
            .unwrap_or(16)
    };
    (parse(0..2), parse(2..4), parse(4..6))
}

#[cfg_attr(
    not(any(target_os = "linux", windows)),
    expect(
        clippy::unnecessary_wraps,
        unused_variables,
        reason = "only Linux and Windows configure platform box windows"
    )
)]
fn configure_platform_box(window: &WebviewWindow, spec: &BoxWindowSpec) -> Result<(), String> {
    #[cfg(target_os = "linux")]
    {
        use gtk::cairo::Region;
        use gtk::prelude::WidgetExt;
        use gtk_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
        if spec.capture_visible {
            friday_platform_linux::capture_visibility::register_visible_window(&spec.title);
        }
        if let Some(ns) = &spec.layer_namespace {
            friday_platform_linux::capture_visibility::register_excluded_layer(ns);
            let gtk_window = window
                .gtk_window()
                .map_err(|err| format!("box gtk_window: {err}"))?;
            if gtk_layer_shell::is_supported() {
                gtk_window.init_layer_shell();
                gtk_window.set_layer(Layer::Overlay);
                gtk_window.set_namespace(ns);
                gtk_window.set_keyboard_mode(KeyboardMode::None);
                gtk_window.set_anchor(Edge::Left, true);
                gtk_window.set_anchor(Edge::Top, true);
                #[expect(clippy::cast_possible_truncation, reason = "screen margin fits in i32")]
                {
                    gtk_window.set_layer_shell_margin(Edge::Left, spec.x.round() as i32);
                    gtk_window.set_layer_shell_margin(Edge::Top, spec.y.round() as i32);
                }
            }
            gtk_window.input_shape_combine_region(Some(&Region::create()));
        }
        Ok(())
    }
    #[cfg(windows)]
    {
        window
            .set_position(tauri::PhysicalPosition::new(spec.x, spec.y))
            .map_err(|err| format!("box set_position: {err}"))?;
        window
            .set_size(tauri::PhysicalSize::new(spec.width, spec.height))
            .map_err(|err| format!("box set_size: {err}"))?;
        window
            .set_ignore_cursor_events(true)
            .map_err(|err| format!("box click-through: {err}"))?;
        Ok(())
    }
    #[cfg(not(any(target_os = "linux", windows)))]
    Ok(())
}

#[cfg_attr(
    not(any(target_os = "linux", windows)),
    expect(
        unused_variables,
        reason = "only Linux and Windows unregister capture visibility on close"
    )
)]
pub(super) fn close_box_window(app: &AppHandle, window: &WebviewWindow, spec: &BoxWindowSpec) {
    #[cfg(target_os = "linux")]
    if spec.capture_visible {
        friday_platform_linux::capture_visibility::unregister_visible_window(&spec.title);
    }
    #[cfg(windows)]
    if spec.capture_visible
        && let Ok(hwnd) = window.hwnd()
    {
        friday_platform_windows::capture_visibility::unregister_visible_window(hwnd.0 as isize);
    }
    close_on_main(app, window);
}
