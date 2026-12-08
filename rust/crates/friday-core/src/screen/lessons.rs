use std::fs;
use std::sync::Arc;
use std::time::{Duration, Instant};

use base64::Engine;
use base64::engine::general_purpose::STANDARD;
use friday_platform::OwnWindows;
use friday_setup::prompts::{CanvasSize, draw as draw_prompt};
use serde_json::{Value, json};

use crate::log::Log;
use crate::screen::displays::ScreenService;
use crate::screen::draw_model::{DrawModel, InkSessionConfig, InkSink};
use crate::screen::image_ops::{brightness_grid, decode_rgba, square_pad_jpeg};
use crate::screen::lesson_store::{LessonStore, statements, unfenced};

pub const DRAW_GRID: u32 = 1000;

pub struct LessonsService {
    store: LessonStore,
    screen: Arc<ScreenService>,
    ink: Arc<dyn InkSink>,
    model: Arc<dyn DrawModel>,
    ink_hex: String,
}

impl std::fmt::Debug for LessonsService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LessonsService")
            .field("store", &self.store)
            .finish_non_exhaustive()
    }
}

impl LessonsService {
    pub fn new(
        store: LessonStore,
        screen: Arc<ScreenService>,
        ink: Arc<dyn InkSink>,
        model: Arc<dyn DrawModel>,
    ) -> Self {
        Self {
            store,
            screen,
            ink,
            model,
            ink_hex: "#38b6ff".to_owned(),
        }
    }

    pub fn store(&self) -> &LessonStore {
        &self.store
    }

    pub fn canvas_size(&self, width: u32) -> (u32, u32) {
        let bounds = self.screen.shown_display().map_or(
            friday_platform::Rect {
                x: 0.0,
                y: 0.0,
                width: 1280.0,
                height: 800.0,
            },
            |d| d.bounds,
        );
        let ratio = if bounds.width > 0.0 {
            bounds.height / bounds.width
        } else {
            800.0 / 1280.0
        };
        #[expect(
            clippy::cast_possible_truncation,
            clippy::cast_sign_loss,
            reason = "positive canvas height fits in u32"
        )]
        let height = (f64::from(width) * ratio).round().max(1.0) as u32;
        (width, height)
    }

    pub async fn draw(&self, request: &str, speak: bool, shot: Option<Vec<u8>>) -> Value {
        if !self.ink.is_available() {
            return json!({
                "error": "Drawing is off: Friday's drawing engine is not installed."
            });
        }
        let canvas = self.canvas_size(DRAW_GRID);
        let picture = match shot {
            Some(bytes) => bytes,
            None => match self
                .screen
                .capture_jpeg(1280, 70, None, OwnWindows::Exclude)
            {
                Ok(bytes) => bytes,
                Err(_) => return json!({ "error": "I can't see the screen right now." }),
            },
        };
        let Ok(square) = square_pad_jpeg(&picture, canvas.0, canvas.1, DRAW_GRID) else {
            return json!({ "error": "I can't see the screen right now." });
        };
        let brightness = decode_rgba(&picture)
            .ok()
            .map(|(w, h, rgba)| brightness_grid(&rgba, w, h));
        let opened = self.ink.begin(InkSessionConfig {
            canvas_width: canvas.0,
            canvas_height: canvas.1,
            ink_hex: self.ink_hex.clone(),
            spoken: speak,
            brightness,
        });
        if !opened {
            return json!({
                "error": "Drawing is off: Friday's drawing engine is not installed."
            });
        }

        let prompt = draw_prompt(CanvasSize {
            width: canvas.0,
            height: canvas.1,
        });
        let b64 = STANDARD.encode(&square);
        let asked = Instant::now();
        let mut raw_program = String::new();
        let mut fed = 0usize;
        let ink = Arc::clone(&self.ink);
        let stream_res = self
            .model
            .stream_program(
                prompt,
                request.to_owned(),
                b64,
                Box::new(|piece| {
                    raw_program.push_str(piece);
                    let ready = statements(&raw_program);
                    if ready.len() > fed {
                        fed = ready.len();
                        ink.feed(ready, false);
                    }
                }),
            )
            .await;
        if let Err(err) = stream_res {
            self.ink.clear();
            return json!({ "error": err.to_string() });
        }
        let program = unfenced(&raw_program);
        Log::write(&format!(
            "lessons: program of {} chars in {:.1} s",
            program.len(),
            asked.elapsed().as_secs_f64()
        ));
        if program.is_empty() {
            self.ink.clear();
            return json!({ "error": "No drawing came back." });
        }
        let lines = self
            .play_program(&program, request, Some(&picture), canvas, true)
            .await;
        if lines.is_empty() {
            return json!({ "error": "The drawing had nothing to say." });
        }
        json!({ "ok": true, "lines": lines, "note": "The drawing is on screen now." })
    }

    pub async fn replay(&self, name: &str) -> Value {
        let Some((folder, lesson)) = self.store.latest_matching(name) else {
            let msg = if name.is_empty() {
                "No lesson is saved yet.".to_owned()
            } else {
                format!("No saved lesson matches {name}.")
            };
            return json!({ "error": msg });
        };
        if folder.join("animation.mov").exists() {
            return json!({
                "error": "Friday no longer replays saved animation lessons. Open animation.mov from the saved lesson folder instead."
            });
        }
        let Ok(program) = fs::read_to_string(folder.join("program.js")) else {
            return json!({ "error": format!("No saved lesson matches {name}.") });
        };
        let picture = fs::read(folder.join("screen.jpg")).ok();
        let brightness = picture
            .as_deref()
            .and_then(|bytes| decode_rgba(bytes).ok())
            .map(|(w, h, rgba)| brightness_grid(&rgba, w, h));
        let canvas = (lesson.canvas_width.max(1), lesson.canvas_height.max(1));
        if !self.ink.begin(InkSessionConfig {
            canvas_width: canvas.0,
            canvas_height: canvas.1,
            ink_hex: self.ink_hex.clone(),
            spoken: true,
            brightness,
        }) {
            return json!({
                "error": "Drawing is off: Friday's drawing engine is not installed."
            });
        }
        let lines = self
            .play_program(
                &program,
                &lesson.question,
                picture.as_deref(),
                canvas,
                false,
            )
            .await;
        json!({ "ok": true, "lesson": lesson.title, "lines": lines })
    }

    pub async fn show_program(
        &self,
        program: &str,
        question: &str,
        picture: Option<&[u8]>,
        speak: bool,
        save: bool,
        canvas_width: u32,
    ) -> Vec<String> {
        let canvas = self.canvas_size(canvas_width);
        let brightness = picture
            .and_then(|bytes| decode_rgba(bytes).ok())
            .map(|(w, h, rgba)| brightness_grid(&rgba, w, h));
        if !self.ink.begin(InkSessionConfig {
            canvas_width: canvas.0,
            canvas_height: canvas.1,
            ink_hex: self.ink_hex.clone(),
            spoken: speak,
            brightness,
        }) {
            return Vec::new();
        }
        self.play_program(program, question, picture, canvas, save)
            .await
    }

    async fn play_program(
        &self,
        program: &str,
        question: &str,
        picture: Option<&[u8]>,
        canvas: (u32, u32),
        save: bool,
    ) -> Vec<String> {
        self.ink.feed(program, true);
        let lines = self.ink.wait_lines(Duration::from_secs(5)).await;
        if save {
            let model = self.model.model_name();
            if let Err(err) = self
                .store
                .write(program, &lines, question, picture, canvas, &model)
            {
                Log::write(&format!("lessons: not saved: {err}"));
            }
        }
        lines
    }
}
