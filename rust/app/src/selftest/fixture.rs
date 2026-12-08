use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use friday_platform::Display;
use tauri::http::header::CONTENT_TYPE;
use tauri::http::{Request, Response, StatusCode};
use tauri::webview::PageLoadEvent;
use tauri::window::Color;
use tauri::{AppHandle, Url, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

use crate::island;

pub(crate) const FIXTURE_RGB: [u8; 3] = [255, 0, 255];
pub(crate) const FIXTURE_SCHEME: &str = "fixture";

const FIXTURE_LABEL: &str = "overlay-fixture";
const FIXTURE_HTML: &str = "<!doctype html><html><head><meta charset=utf-8><style>\
html,body{margin:0;width:100%;height:100%;background:#ff00ff;overflow:hidden;user-select:none}\
</style></head><body><script>\
document.addEventListener('pointerdown',e=>{\
fetch('/click?x='+Math.round(e.clientX)+'&y='+Math.round(e.clientY)).catch(()=>{});\
});\
const mark=()=>fetch('/ready').catch(()=>{});\
requestAnimationFrame(()=>requestAnimationFrame(mark));\
window.addEventListener('load',mark,{once:true});\
</script></body></html>";

#[derive(Clone, Default)]
pub(crate) struct Fixture {
    ready: Arc<AtomicBool>,
    clicks: Arc<AtomicUsize>,
    requests: Arc<AtomicUsize>,
    html_requests: Arc<AtomicUsize>,
    page_started: Arc<AtomicUsize>,
    page_finished: Arc<AtomicUsize>,
}

impl Fixture {
    pub(crate) fn new() -> Self {
        Self::default()
    }

    pub(crate) fn handle_request(&self, request: &Request<Vec<u8>>) -> Response<Vec<u8>> {
        self.requests.fetch_add(1, Ordering::AcqRel);
        let path = request.uri().path();
        let builder = if path.starts_with("/ready") {
            self.ready.store(true, Ordering::Release);
            Response::builder().status(StatusCode::NO_CONTENT)
        } else if path.starts_with("/click") {
            self.clicks.fetch_add(1, Ordering::AcqRel);
            Response::builder().status(StatusCode::NO_CONTENT)
        } else {
            self.html_requests.fetch_add(1, Ordering::AcqRel);
            return Response::builder()
                .status(StatusCode::OK)
                .header(CONTENT_TYPE, "text/html; charset=utf-8")
                .body(FIXTURE_HTML.as_bytes().to_vec())
                .unwrap_or_else(|_| Response::new(Vec::new()));
        };
        builder
            .body(Vec::new())
            .unwrap_or_else(|_| Response::new(Vec::new()))
    }

    pub(crate) fn open_window(
        &self,
        app: &AppHandle,
        display: &Display,
    ) -> Result<WebviewWindow, String> {
        #[cfg(windows)]
        let raw_url = format!("http://{FIXTURE_SCHEME}.localhost/");
        #[cfg(not(windows))]
        let raw_url = format!("{FIXTURE_SCHEME}://localhost/");
        let url = Url::parse(&raw_url).map_err(|error| format!("fixture url: {error}"))?;
        let started = Arc::clone(&self.page_started);
        let finished = Arc::clone(&self.page_finished);
        let builder =
            WebviewWindowBuilder::new(app, FIXTURE_LABEL, WebviewUrl::CustomProtocol(url))
                .title("Friday Overlay Fixture")
                .decorations(false)
                .shadow(false)
                .skip_taskbar(true)
                .background_color(Color(FIXTURE_RGB[0], FIXTURE_RGB[1], FIXTURE_RGB[2], 255))
                .on_page_load(move |_window, payload| match payload.event() {
                    PageLoadEvent::Started => {
                        started.fetch_add(1, Ordering::AcqRel);
                    }
                    PageLoadEvent::Finished => {
                        finished.fetch_add(1, Ordering::AcqRel);
                    }
                });
        #[cfg(not(target_os = "macos"))]
        let builder = if let Some(dir) = island::webview_data_dir() {
            builder.data_directory(dir)
        } else {
            builder
        };
        #[cfg(target_os = "linux")]
        let builder = {
            let _ = display;
            builder.fullscreen(true)
        };
        #[cfg(not(target_os = "linux"))]
        let builder = {
            let scale = if display.scale > 0.0 {
                display.scale
            } else {
                1.0
            };
            builder
                .position(display.bounds.x / scale, display.bounds.y / scale)
                .inner_size(display.bounds.width / scale, display.bounds.height / scale)
        };
        let window = builder
            .build()
            .map_err(|error| format!("build fixture window: {error}"))?;
        window
            .show()
            .map_err(|error| format!("show fixture: {error}"))?;
        Ok(window)
    }

    pub(crate) fn wait_ready(&self, timeout: Duration) -> bool {
        let deadline = Instant::now() + timeout;
        while Instant::now() < deadline {
            if self.ready.load(Ordering::Acquire) {
                return true;
            }
            thread::sleep(Duration::from_millis(25));
        }
        self.ready.load(Ordering::Acquire)
    }

    pub(crate) fn clicks(&self) -> usize {
        self.clicks.load(Ordering::Acquire)
    }

    pub(crate) fn diagnostics(&self) -> String {
        format!(
            "requests={} html={} page_started={} page_finished={} ready={} data_dir={:?}",
            self.requests.load(Ordering::Acquire),
            self.html_requests.load(Ordering::Acquire),
            self.page_started.load(Ordering::Acquire),
            self.page_finished.load(Ordering::Acquire),
            self.ready.load(Ordering::Acquire),
            island::webview_data_dir(),
        )
    }
}
