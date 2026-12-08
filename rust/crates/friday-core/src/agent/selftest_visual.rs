use std::collections::BTreeSet;
use std::path::Path;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_platform::{
    CaptureOptions, CaptureRequest, Display, DisplayId, Frame, PlatformError, Rect, Screen,
};
use tokio::net::TcpListener;
use tokio::time::timeout;

use crate::screen::displays::ScreenService;
use crate::screen::draw_model::{DrawModel, InkSessionConfig, InkSink};
use crate::screen::image_ops::encode_jpeg;
use crate::screen::lasso::LassoState;
use crate::screen::lesson_store::LessonStore;
use crate::screen::lessons::LessonsService;
use crate::{FridayError, FridayHome};

use super::ports::AgentFuture;
use super::selftest_mock::{
    BOUND, MockError, accept_and_setup, audio_reply, check, expect_close, recv_json, send_json,
    spawn_live_agent, wait_notice,
};
use super::types::AgentNotice;

#[derive(Debug)]
struct HeadlessScreen;

impl Screen for HeadlessScreen {
    fn displays(&self) -> Result<Vec<Display>, PlatformError> {
        Ok(vec![Display {
            id: DisplayId(0),
            name: "Virtual".to_owned(),
            bounds: Rect {
                x: 0.0,
                y: 0.0,
                width: 1920.0,
                height: 1080.0,
            },
            scale: 1.0,
        }])
    }

    fn capture(&self, _req: CaptureRequest) -> Result<Frame, PlatformError> {
        Ok(Frame {
            display: DisplayId(0),
            bounds: Rect {
                x: 0.0,
                y: 0.0,
                width: 1920.0,
                height: 1080.0,
            },
            width: 4,
            height: 4,
            rgba: vec![240u8; 4 * 4 * 4],
        })
    }

    fn capture_with(&self, _opts: CaptureOptions) -> Result<Frame, PlatformError> {
        self.capture(CaptureRequest {
            display: None,
            cursor: false,
        })
    }
}

#[derive(Debug, Default)]
struct RecordingInkSink {
    heard: Mutex<Vec<String>>,
}

impl InkSink for RecordingInkSink {
    fn is_available(&self) -> bool {
        true
    }

    fn begin(&self, _config: InkSessionConfig) -> bool {
        true
    }

    fn feed(&self, program: &str, _done: bool) {
        let mut guard = self.heard.lock().unwrap_or_else(PoisonError::into_inner);
        for line in program.lines() {
            if let Some(rest) = line.trim().strip_prefix("say(")
                && let Some(inner) = rest.strip_suffix(");").or_else(|| rest.strip_suffix(')'))
            {
                let cleaned = inner.trim().trim_matches('"').trim_matches('\'');
                if !cleaned.is_empty() && !guard.iter().any(|existing| existing == cleaned) {
                    guard.push(cleaned.to_owned());
                }
            }
        }
    }

    fn line_start(&self, _index: usize) {}
    fn line_end(&self, _index: usize) {}
    fn finish(&self) {}
    fn clear(&self) {}

    fn wait_lines(&self, _timeout: Duration) -> AgentFuture<'_, Vec<String>> {
        let lines = self
            .heard
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone();
        Box::pin(async move { lines })
    }

    fn wait_done(&self, _timeout: Duration) -> AgentFuture<'_, Option<Vec<String>>> {
        Box::pin(async { Some(Vec::new()) })
    }

    fn snapshot(&self, _path: &Path) -> AgentFuture<'_, bool> {
        Box::pin(async { true })
    }
}

#[derive(Debug)]
struct ScriptedDrawModel;

impl DrawModel for ScriptedDrawModel {
    fn model_name(&self) -> String {
        "scripted-draw".to_owned()
    }

    fn stream_program<'a>(
        &'a self,
        _system_prompt: String,
        _request: String,
        _square_jpeg_b64: String,
        mut on_chunk: Box<dyn FnMut(&str) + Send + 'a>,
    ) -> AgentFuture<'a, Result<(), FridayError>> {
        Box::pin(async move {
            on_chunk("say(\"Here is the Save button.\");\nring(500, 500, 60);\n");
            Ok(())
        })
    }
}

pub(super) async fn run_draw_aloud(home: &FridayHome) -> Result<(), MockError> {
    let screen = Arc::new(ScreenService::new(
        Arc::new(HeadlessScreen),
        Arc::new(LassoState::default()),
    ));
    let ink = Arc::new(RecordingInkSink::default());
    let model = Arc::new(ScriptedDrawModel);
    let lessons = LessonsService::new(
        LessonStore::new(home.join("lessons")),
        screen,
        Arc::clone(&ink) as Arc<dyn InkSink>,
        model,
    );
    let shot = encode_jpeg(&vec![240u8; 16 * 16 * 4], 16, 16, 80)
        .map_err(|_| MockError::Check("encode draw-aloud shot"))?;
    let draw_result = lessons
        .draw(
            "Draw a ring around the Save button on my screen.",
            true,
            Some(shot),
        )
        .await;
    check(draw_result.get("error").is_none(), "draw succeeded")?;
    let lines = ink
        .heard
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone();
    check(!lines.is_empty(), "draw captured narration lines")?;

    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (agent, mut notices) = spawn_live_agent(home, &listener, None, None)?;
    let spoken = lines.join(" ");
    let server = async {
        let mut socket = accept_and_setup(&listener, Some(false)).await?;
        let _prompt = recv_json(&mut socket, "draw-aloud prompt").await?;
        send_json(
            &mut socket,
            &audio_reply("Draw a ring around the Save button on my screen.", &spoken),
        )
        .await?;
        expect_close(&mut socket).await
    };
    let client = async {
        agent.start();
        let _ready = wait_notice(&mut notices, "draw-aloud ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent.say("Draw a ring around the Save button on my screen.");
        let ex = wait_notice(&mut notices, "draw-aloud exchange", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.end("done");
        let _ended = wait_notice(&mut notices, "draw-aloud ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        agent.shutdown().await;
        let AgentNotice::Exchange { assistant, .. } = ex else {
            return Err(MockError::Check("draw-aloud exchange shape"));
        };
        let sentences: Vec<String> = assistant
            .to_lowercase()
            .split(['.', '!', '?'])
            .map(|s| {
                s.chars()
                    .filter(|c| c.is_alphanumeric())
                    .collect::<String>()
            })
            .filter(|s| !s.is_empty())
            .collect();
        let unique: BTreeSet<&str> = sentences.iter().map(String::as_str).collect();
        check(
            !sentences.is_empty() && sentences.len() == unique.len(),
            "draw-aloud single turn no repeated sentences",
        )
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("draw-aloud deadline"))??;
    Ok(())
}
