use gtk::cairo::{RectangleInt, Region};
use gtk::prelude::WidgetExt;
use gtk_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
use tauri::WebviewWindow;

use super::HitRect;

/// Must run on the main thread before the window is first shown: a surface
/// can only join the layer shell while it is unmapped.
pub(super) fn place(window: &WebviewWindow) -> tauri::Result<()> {
    let gtk_window = window.gtk_window()?;
    if gtk_layer_shell::is_supported() {
        gtk_window.init_layer_shell();
        gtk_window.set_layer(Layer::Overlay);
        gtk_window.set_namespace("friday-island");
        gtk_window.set_keyboard_mode(KeyboardMode::None);
        gtk_window.set_anchor(Edge::Top, true);
    }
    gtk_window.input_shape_combine_region(Some(&Region::create()));
    Ok(())
}

pub(super) fn set_interactive(window: &WebviewWindow, rects: Vec<HitRect>) -> tauri::Result<()> {
    let target = window.clone();
    window.run_on_main_thread(move || match target.gtk_window() {
        Ok(gtk_window) => {
            let rects: Vec<RectangleInt> = rects
                .iter()
                .map(|rect| RectangleInt::new(rect.x, rect.y, rect.width, rect.height))
                .collect();
            gtk_window.input_shape_combine_region(Some(&Region::create_rectangles(&rects)));
        }
        Err(error) => eprintln!("island: {error}"),
    })
}

pub(super) fn set_keyboard_focus(window: &WebviewWindow, focus: bool) -> tauri::Result<()> {
    let target = window.clone();
    let mode = if focus {
        KeyboardMode::OnDemand
    } else {
        KeyboardMode::None
    };
    window.run_on_main_thread(move || match target.gtk_window() {
        Ok(gtk_window) => {
            if gtk_layer_shell::is_supported() {
                gtk_window.set_keyboard_mode(mode);
            }
        }
        Err(error) => eprintln!("island: {error}"),
    })
}
