pub mod desktop_format;
pub mod desktop_tools;
pub mod display_layout;
pub mod displays;
pub mod draw_model;
pub mod image_ops;
pub mod lasso;
pub mod lasso_mark;
pub mod lesson_store;
pub mod lessons;
#[cfg(test)]
mod tests;
#[cfg(test)]
mod tests_lessons;

pub use desktop_tools::{SCREEN_TOOL_NAMES, ScreenToolHandler, ScreenTools};
pub use display_layout::{DisplayInfo, describe_displays};
pub use displays::ScreenService;
pub use draw_model::{DrawModel, InkSessionConfig, InkSink, ProviderDrawModel};
pub use image_ops::{
    brightness_grid, decode_rgba, encode_jpeg, encode_png, fraction_changed, image_distance,
    resize_rgba, square_pad_jpeg, thumbnail_gray,
};
pub use lasso::{LassoPoint, LassoState, has_stroke};
pub use lasso_mark::{mark_jpeg, mark_rgba, smooth_points};
pub use lesson_store::{LessonRecord, LessonStore, extract_lesson_title, statements, unfenced};
pub use lessons::LessonsService;
