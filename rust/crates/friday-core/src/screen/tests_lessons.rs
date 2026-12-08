use std::fs;
use std::path::Path;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_platform::{
    BrowserTab, DesktopEnv, Display, DisplayId, InstalledApp, OwnWindows, PlatformError, Rect,
    WindowInfo,
};
use serde_json::json;

use super::desktop_tools::{ScreenToolHandler, ScreenTools};
use super::displays::ScreenService;
use super::draw_model::{DrawModel, InkSessionConfig, InkSink};
use super::lasso::LassoState;
use super::lesson_store::LessonStore;
use super::lessons::LessonsService;
use super::tests::{FakeScreen, TestResult};
use crate::FridayError;
use crate::agent::AgentFuture;

#[derive(Debug, Default)]
struct FakeDesktop {
    windows: Vec<WindowInfo>,
    apps: Vec<InstalledApp>,
    launched: Mutex<Vec<String>>,
    tabs: Vec<BrowserTab>,
}

impl DesktopEnv for FakeDesktop {
    fn windows(&self) -> Result<Vec<WindowInfo>, PlatformError> {
        Ok(self.windows.clone())
    }
    fn focused_app(&self) -> Result<Option<String>, PlatformError> {
        Ok(self
            .windows
            .iter()
            .find(|w| w.focused)
            .map(|w| w.app.clone()))
    }
    fn installed_apps(&self) -> Result<Vec<InstalledApp>, PlatformError> {
        Ok(self.apps.clone())
    }
    fn launch_app(&self, app: &InstalledApp) -> Result<(), PlatformError> {
        self.launched
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(app.name.clone());
        Ok(())
    }
    fn open_url(&self, url: &str) -> Result<(), PlatformError> {
        if url.starts_with("https://") {
            Ok(())
        } else {
            Err(PlatformError::failed("open_url", "bad scheme"))
        }
    }
    fn list_tabs(&self) -> Result<Vec<BrowserTab>, PlatformError> {
        Ok(self.tabs.clone())
    }
    fn switch_tab(&self, id: &str) -> Result<(), PlatformError> {
        if self.tabs.iter().any(|t| t.id == id) {
            Ok(())
        } else {
            Err(PlatformError::failed("switch_tab", "missing"))
        }
    }
}

#[derive(Debug, Default)]
struct FakeInk {
    fed: Mutex<Vec<String>>,
}

impl InkSink for FakeInk {
    fn is_available(&self) -> bool {
        true
    }
    fn begin(&self, _config: InkSessionConfig) -> bool {
        true
    }
    fn feed(&self, program: &str, _done: bool) {
        self.fed
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(program.to_owned());
    }
    fn line_start(&self, _index: usize) {}
    fn line_end(&self, _index: usize) {}
    fn finish(&self) {}
    fn clear(&self) {}
    fn wait_lines(&self, _timeout: Duration) -> AgentFuture<'_, Vec<String>> {
        Box::pin(async { vec!["First beat".to_owned(), "Second beat".to_owned()] })
    }
    fn wait_done(&self, _timeout: Duration) -> AgentFuture<'_, Option<Vec<String>>> {
        Box::pin(async { Some(Vec::new()) })
    }
    fn snapshot(&self, _path: &Path) -> AgentFuture<'_, bool> {
        Box::pin(async { true })
    }
}

#[derive(Debug)]
struct FakeDrawModel(String);

impl DrawModel for FakeDrawModel {
    fn model_name(&self) -> String {
        "fake-draw".to_owned()
    }
    fn stream_program<'a>(
        &'a self,
        _system_prompt: String,
        _request: String,
        _square_jpeg_b64: String,
        mut on_chunk: Box<dyn FnMut(&str) + Send + 'a>,
    ) -> AgentFuture<'a, Result<(), FridayError>> {
        let code = self.0.clone();
        Box::pin(async move {
            on_chunk(&code);
            Ok(())
        })
    }
}

#[tokio::test]
async fn lesson_store_and_service_draw_save_replay_and_refuse_legacy_mov() -> TestResult {
    let tmp = tempfile::tempdir()?;
    let store = LessonStore::new(tmp.path().join("lessons"));
    let fake_screen = Arc::new(FakeScreen {
        displays: vec![Display {
            id: DisplayId(1),
            name: "DP-1".to_owned(),
            bounds: Rect {
                x: 0.0,
                y: 0.0,
                width: 1280.0,
                height: 800.0,
            },
            scale: 1.0,
        }],
        pointer: Mutex::new(DisplayId(1)),
        last_own_windows: Mutex::new(None),
    });
    let screen = Arc::new(ScreenService::new(
        fake_screen.clone(),
        Arc::new(LassoState::default()),
    ));
    let ink = Arc::new(FakeInk::default());
    let model = Arc::new(FakeDrawModel(
        "```js\nstep(1); say(\"Hello\");\nlessonTitle(\"Demo Lesson\");\n```".to_owned(),
    ));
    let service = Arc::new(LessonsService::new(
        store.clone(),
        screen.clone(),
        ink,
        model,
    ));
    let drawn = service.draw("Explain this", false, None).await;
    assert_eq!(drawn.get("ok"), Some(&json!(true)));
    assert_eq!(
        *fake_screen
            .last_own_windows
            .lock()
            .unwrap_or_else(PoisonError::into_inner),
        Some(OwnWindows::Exclude)
    );
    assert_eq!(store.saved().len(), 1);
    let replayed = service.replay("demo").await;
    assert_eq!(replayed.get("ok"), Some(&json!(true)));
    assert_eq!(replayed.get("lesson"), Some(&json!("Demo Lesson")));

    let first_folder = store
        .saved()
        .into_iter()
        .next()
        .ok_or("missing saved lesson")?;
    let legacy_dir = store.root().join("2026-01-01 10.00.00 Legacy");
    fs::create_dir_all(&legacy_dir)?;
    fs::write(
        legacy_dir.join("lesson.json"),
        fs::read(first_folder.join("lesson.json"))?,
    )?;
    fs::write(legacy_dir.join("animation.mov"), b"mov")?;
    let legacy_res = service.replay("legacy").await;
    assert!(
        legacy_res
            .get("error")
            .and_then(serde_json::Value::as_str)
            .is_some_and(|e| e.contains("animation.mov"))
    );

    let tools = ScreenTools::new(screen, Arc::new(FakeDesktop::default()), Some(service));
    assert!(tools.handles("list_open"));
    assert!(!tools.handles("click"));
    assert!(!tools.handles("type_text"));
    Ok(())
}
