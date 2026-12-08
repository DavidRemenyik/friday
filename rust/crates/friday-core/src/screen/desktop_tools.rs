use std::collections::BTreeSet;
use std::sync::Arc;
use std::time::Duration;

use friday_platform::DesktopEnv;
use serde_json::{Value, json};

use crate::agent::AgentFuture;
use crate::screen::desktop_format::{
    AppMatch, format_list_open, format_tabs, select_app_match, squashed,
};
use crate::screen::displays::ScreenService;
use crate::screen::lessons::LessonsService;

pub const SCREEN_TOOL_NAMES: &[&str] = &[
    "list_open",
    "open_app",
    "list_tabs",
    "switch_tab",
    "open_url",
    "show_screen",
    "look_at_screen",
    "draw",
    "replay_lesson",
];

pub trait ScreenToolHandler: Send + Sync + std::fmt::Debug {
    fn handles(&self, name: &str) -> bool;
    fn call<'a>(&'a self, name: &'a str, args: &'a Value) -> AgentFuture<'a, Value>;
}

pub struct ScreenTools {
    screen: Arc<ScreenService>,
    desktop: Arc<dyn DesktopEnv>,
    lessons: Option<Arc<LessonsService>>,
}

impl std::fmt::Debug for ScreenTools {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ScreenTools").finish_non_exhaustive()
    }
}

impl ScreenTools {
    pub fn new(
        screen: Arc<ScreenService>,
        desktop: Arc<dyn DesktopEnv>,
        lessons: Option<Arc<LessonsService>>,
    ) -> Self {
        Self {
            screen,
            desktop,
            lessons,
        }
    }

    pub fn list_open(&self) -> Value {
        let displays = self.screen.displays().unwrap_or_default();
        let windows = self.desktop.windows().unwrap_or_default();
        format_list_open(&displays, self.screen.shown_number(), &windows)
    }

    pub fn open_app(&self, name: &str) -> Value {
        let wanted = squashed(name);
        if wanted.is_empty() {
            return json!({ "error": "Name the app to open." });
        }
        let installed = match self.desktop.installed_apps() {
            Ok(apps) => apps,
            Err(err) => {
                return json!({ "error": format!("Could not read installed apps: {err}") });
            }
        };
        let running: BTreeSet<String> = self
            .desktop
            .windows()
            .unwrap_or_default()
            .into_iter()
            .map(|w| squashed(&w.app))
            .collect();
        match select_app_match(&wanted, &installed, &running) {
            AppMatch::Chosen(app) => match self.desktop.launch_app(app) {
                Ok(()) => json!({ "ok": true, "opened": app.name }),
                Err(err) => json!({ "error": format!("Could not open \"{}\": {err}", app.name) }),
            },
            AppMatch::Ambiguous(matches) => json!({
                "note": format!("Several installed apps match \"{name}\"; nothing was opened. Call open_app again with the full name of the one meant."),
                "matches": matches,
            }),
            AppMatch::None => json!({ "error": format!("No installed app matches \"{name}\".") }),
        }
    }

    pub fn list_tabs(&self) -> Value {
        match self.desktop.list_tabs() {
            Ok(tabs) => format_tabs(&tabs),
            Err(err) => json!({ "error": format!("Could not read browser tabs: {err}") }),
        }
    }

    pub fn switch_tab(&self, id: &str) -> Value {
        match self.desktop.switch_tab(id) {
            Ok(()) => json!({ "ok": true }),
            Err(err) => json!({ "error": err.to_string() }),
        }
    }

    pub fn open_url(&self, url: &str) -> Value {
        match self.desktop.open_url(url) {
            Ok(()) => json!({ "ok": true }),
            Err(err) => json!({ "error": format!("Could not open {url}: {err}") }),
        }
    }

    pub fn front(&self) -> String {
        self.desktop
            .focused_app()
            .ok()
            .flatten()
            .unwrap_or_else(|| "unknown".to_owned())
    }
}

impl ScreenToolHandler for ScreenTools {
    fn handles(&self, name: &str) -> bool {
        SCREEN_TOOL_NAMES.contains(&name)
    }

    fn call<'a>(&'a self, name: &'a str, args: &'a Value) -> AgentFuture<'a, Value> {
        let str_arg = |key: &str| {
            args.get(key)
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned()
        };
        let int_arg = |key: &str| {
            args.get(key)
                .and_then(|v| {
                    v.as_i64().or_else(|| {
                        #[expect(
                            clippy::cast_possible_truncation,
                            reason = "screen number fits in i64"
                        )]
                        v.as_f64().map(|f| f as i64)
                    })
                })
                .and_then(|n| i32::try_from(n).ok())
                .unwrap_or(0)
        };
        Box::pin(async move {
            match name {
                "look_at_screen" => json!({ "ok": true }),
                "show_screen" => self.screen.show(int_arg("screen")),
                "list_open" => self.list_open(),
                "list_tabs" => self.list_tabs(),
                "open_app" => {
                    let mut res = self.open_app(&str_arg("name"));
                    self.screen.settle(Duration::from_millis(1200)).await;
                    attach_front(&mut res, self.front());
                    res
                }
                "open_url" => {
                    let mut res = self.open_url(&str_arg("url"));
                    self.screen.settle(Duration::from_millis(1200)).await;
                    attach_front(&mut res, self.front());
                    res
                }
                "switch_tab" => {
                    let mut res = self.switch_tab(&str_arg("id"));
                    self.screen.settle(Duration::from_millis(1200)).await;
                    attach_front(&mut res, self.front());
                    res
                }
                "draw" => match &self.lessons {
                    Some(lessons) => lessons.draw(&str_arg("request"), false, None).await,
                    None => json!({
                        "error": "Drawing is off: Friday's drawing engine is not installed."
                    }),
                },
                "replay_lesson" => match &self.lessons {
                    Some(lessons) => lessons.replay(&str_arg("name")).await,
                    None => json!({
                        "error": "Drawing is off: Friday's drawing engine is not installed."
                    }),
                },
                other => json!({ "error": format!("Unknown screen tool {other}") }),
            }
        })
    }
}

fn attach_front(res: &mut Value, front: String) {
    if let Value::Object(map) = res
        && !map.contains_key("error")
    {
        map.insert("front".to_owned(), Value::String(front));
    }
}
