use std::fs;
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use friday_core::FridayError;
use friday_core::agent::AgentFuture;
use friday_core::screen::{DrawModel, InkSink, LessonStore, LessonsService, image_distance};

use crate::ink_overlay::TauriInkSink;

pub(super) const PROGRAM_2D: &str = r#"step(1); say("First I circle the button and name it.");
ring(240, 160, 150, 60, "Save");
underline(520, 300, 180);
step(2); say("Then I leave a note beside it.");
num(820, 180, 1);
write(900, 420, "Saved lessons replay");
lessonTitle("Selftest lesson");"#;

pub(super) const PROGRAM_3D: &str = r#"step(1); say("Here is a 3D cube standing on its base.");
const f = figure(260, 110, 480, 420, { tilt: 20, spin: 0.6 });
f.box("base", [0, -0.45, 0], [1.4, 0.12, 1.4], { mat: "glass" });
f.box("cube", [0, 0.15, 0], [0.9, 0.9, 0.9], { mat: "glow" });
f.label("cube", "Cube");
lessonTitle("3D Cube");"#;

#[derive(Debug)]
pub(super) struct Scripted3DModel;

impl DrawModel for Scripted3DModel {
    fn model_name(&self) -> String {
        friday_core::env::DRAW_MODEL.to_owned()
    }

    fn stream_program<'a>(
        &'a self,
        _system_prompt: String,
        _request: String,
        _square_jpeg_b64: String,
        mut on_chunk: Box<dyn FnMut(&str) + Send + 'a>,
    ) -> AgentFuture<'a, Result<(), FridayError>> {
        Box::pin(async move {
            for line in PROGRAM_3D.lines() {
                on_chunk(line);
                on_chunk("\n");
            }
            Ok(())
        })
    }
}

pub(super) async fn verify_first_and_replay(
    service: &LessonsService,
    ink: &Arc<TauriInkSink>,
    store: &LessonStore,
    before: usize,
    baseline_bytes: &[u8],
    shot_a: &Path,
    shot_b: &Path,
) -> Option<Vec<String>> {
    let lines = service
        .show_program(PROGRAM_2D, "selftest", None, false, true, 1280)
        .await;
    let first_errors = ink.wait_done(Duration::from_secs(45)).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let saved_a = ink.snapshot(shot_a).await;
    let saved_folders = store.saved();
    let latest_ok = saved_folders.last().and_then(|dir| {
        let lesson = LessonStore::read(dir)?;
        let prog = fs::read_to_string(dir.join("program.js")).ok()?;
        Some(lesson.title == "Selftest lesson" && lesson.lines == lines && prog == PROGRAM_2D)
    });
    let bytes_a = fs::read(shot_a).unwrap_or_default();
    let inked = image_distance(&bytes_a, Some(baseline_bytes));
    eprintln!(
        "lessons: first lines={} errors={first_errors:?} saved_a={saved_a} count_delta={} inked={inked:.4}",
        lines.len(),
        saved_folders.len().saturating_sub(before)
    );
    if lines.len() != 2
        || first_errors.as_deref() != Some(&[])
        || !saved_a
        || saved_folders.len() != before + 1
        || latest_ok != Some(true)
        || inked <= 0.004
    {
        return None;
    }

    ink.clear();
    tokio::time::sleep(Duration::from_millis(250)).await;
    let replay_res = service.replay("selftest").await;
    let replay_lines: Vec<String> = replay_res
        .get("lines")
        .and_then(serde_json::Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default();
    for idx in 0..replay_lines.len() {
        ink.line_start(idx);
        tokio::time::sleep(Duration::from_millis(120)).await;
        ink.line_end(idx);
    }
    ink.finish();
    let second_errors = ink.wait_done(Duration::from_secs(30)).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let saved_b = ink.snapshot(shot_b).await;
    let bytes_b = fs::read(shot_b).unwrap_or_default();
    let diff = image_distance(&bytes_a, Some(&bytes_b));
    eprintln!(
        "lessons: replay lines={} errors={second_errors:?} saved_b={saved_b} diff={diff:.4}",
        replay_lines.len()
    );
    (replay_lines == lines && second_errors.as_deref() == Some(&[]) && saved_b && diff < 0.02)
        .then_some(lines)
}

pub(super) async fn verify_3d_stream(
    service: &LessonsService,
    ink: &Arc<TauriInkSink>,
    store: &LessonStore,
    before: usize,
    baseline_bytes: &[u8],
    shot_3d: &Path,
) -> bool {
    ink.clear();
    tokio::time::sleep(Duration::from_millis(250)).await;
    let drawn = service
        .draw(
            "Make a 3D model of a cube standing on a flat base.",
            false,
            Some(baseline_bytes.to_vec()),
        )
        .await;
    let third_errors = ink.wait_done(Duration::from_secs(30)).await;
    tokio::time::sleep(Duration::from_millis(450)).await;
    let saved_3d = ink.snapshot(shot_3d).await;
    let bytes_3d = fs::read(shot_3d).unwrap_or_default();
    let inked_3d = image_distance(&bytes_3d, Some(baseline_bytes));
    eprintln!(
        "lessons: 3d ok={:?} errors={third_errors:?} saved_3d={saved_3d} inked_3d={inked_3d:.4} saved_total={}",
        drawn.get("ok"),
        store.saved().len()
    );
    drawn.get("ok") == Some(&serde_json::json!(true))
        && third_errors.as_deref() == Some(&[])
        && saved_3d
        && inked_3d > 0.004
        && store.saved().len() == before + 2
}
