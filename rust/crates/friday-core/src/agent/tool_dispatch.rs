use std::sync::Arc;

use serde_json::{Value, json};

use crate::files;
use crate::guide;
use crate::memory::Memory;
use crate::plugins::PluginManager;
use crate::provider::Provider;

use super::tools::{ToolHandlerKind, ToolRegistry};

pub(super) async fn dispatch_tool(
    name: &str,
    args: &Value,
    memory: &Arc<Memory>,
    plugins: Option<&Arc<PluginManager>>,
    provider: Option<&Arc<Provider>>,
) -> Value {
    if let Some(manager) = plugins {
        let manager = Arc::clone(manager);
        let tool = name.to_owned();
        let args_cloned = args.clone();
        if let Ok(Some(reply)) =
            tokio::task::spawn_blocking(move || manager.call_tool(&tool, &args_cloned, None)).await
        {
            return ToolRegistry::finished(reply);
        }
    }
    let raw = match name {
        "remember" => run_remember(memory, args),
        "recall" => run_recall(memory, args),
        "list_files" => {
            let path = str_arg(args, "path").to_owned();
            tokio::task::spawn_blocking(move || files::list_files(&path))
                .await
                .unwrap_or_else(|err| json!({ "error": err.to_string() }))
        }
        "read_file" => {
            let path = str_arg(args, "path").to_owned();
            let from_line = usize::try_from(int_arg(args, "from_line").max(0)).unwrap_or(0);
            tokio::task::spawn_blocking(move || files::read_file(&path, from_line))
                .await
                .unwrap_or_else(|err| json!({ "error": err.to_string() }))
        }
        "search_files" => {
            let path = str_arg(args, "path").to_owned();
            let query = str_arg(args, "query").to_owned();
            tokio::task::spawn_blocking(move || files::search_files(&path, &query))
                .await
                .unwrap_or_else(|err| json!({ "error": err.to_string() }))
        }
        "friday_guide" => guide::run(args),
        "web_search" => run_web_search(provider, str_arg(args, "query")).await,
        other => match ToolRegistry::lookup(other) {
            Some(ToolHandlerKind::Later(milestone)) => json!({
                "error": format!("Tool '{other}' is not available on this system yet (planned for {milestone}).")
            }),
            _ => json!({ "error": format!("Unknown tool {other}") }),
        },
    };
    ToolRegistry::finished(raw)
}

fn run_remember(memory: &Memory, args: &Value) -> Value {
    if !str_arg(args, "url").is_empty() {
        return json!({
            "error": "Saving links or files by URL in remember is not available on this system yet."
        });
    }
    let kind_raw = str_arg(args, "kind");
    let kind = if kind_raw.is_empty() {
        "fact"
    } else {
        kind_raw
    };
    let text = str_arg(args, "text");
    let title_raw = str_arg(args, "title");
    let title = (!title_raw.is_empty()).then_some(title_raw);
    let stored = memory.add(kind, text, title, false);
    json!({ "ok": true, "stored": stored })
}

fn run_recall(memory: &Memory, args: &Value) -> Value {
    let scope_raw = str_arg(args, "scope");
    let scope = if scope_raw.is_empty() {
        "all"
    } else {
        scope_raw
    };
    memory.recall(str_arg(args, "query"), scope)
}

async fn run_web_search(provider: Option<&Arc<Provider>>, query: &str) -> Value {
    let Some(provider) = provider else {
        return json!({ "error": "Web search needs your OpenAI API key in Account settings." });
    };
    let ctx = provider.dispatch_context();
    let snap = provider.snapshot();
    match crate::provider::backend_openai::web_search(&ctx.http, query, &snap).await {
        Ok(reply) => reply,
        Err(err) => json!({ "error": err.to_string() }),
    }
}

fn str_arg<'a>(args: &'a Value, key: &str) -> &'a str {
    args.get(key).and_then(Value::as_str).unwrap_or("")
}

fn int_arg(args: &Value, key: &str) -> i64 {
    args.get(key)
        .and_then(|v| {
            v.as_i64().or_else(|| {
                #[expect(
                    clippy::cast_possible_truncation,
                    reason = "JSON numeric line parameter converts to integer line number"
                )]
                v.as_f64().map(|f| f as i64)
            })
        })
        .unwrap_or(0)
}
