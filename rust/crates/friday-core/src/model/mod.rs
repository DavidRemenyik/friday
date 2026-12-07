mod parse;

use std::collections::BTreeSet;
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use serde_json::{Map, Value, json};

use crate::provider::{EventStream, Provider, ProviderError, ProviderSnapshot};

pub use parse::{check, content, extract_json, text};

pub const DEFAULT_TIMEOUT: Duration = Duration::from_secs(120);

pub type ToolFuture<'a> = Pin<Box<dyn Future<Output = Value> + Send + 'a>>;

pub trait ToolExecutor: Send + Sync {
    fn run<'a>(&'a self, name: &'a str, args: Value) -> ToolFuture<'a>;
}

#[derive(Debug, Default, Clone, Copy)]
pub struct NoopToolExecutor;

impl ToolExecutor for NoopToolExecutor {
    fn run<'a>(&'a self, name: &'a str, _args: Value) -> ToolFuture<'a> {
        let name = name.to_owned();
        Box::pin(async move { json!({ "error": format!("Unknown tool {name}") }) })
    }
}

#[derive(Debug, Clone)]
pub struct StructuredRequest<'a> {
    pub model: &'a str,
    pub instruction: &'a str,
    pub prompt: &'a str,
    pub images: &'a [&'a [u8]],
    pub tools: &'a [Value],
    pub timeout: Duration,
}

impl<'a> StructuredRequest<'a> {
    pub const fn new(model: &'a str, instruction: &'a str, prompt: &'a str) -> Self {
        Self {
            model,
            instruction,
            prompt,
            images: &[],
            tools: &[],
            timeout: DEFAULT_TIMEOUT,
        }
    }
}

#[derive(Debug, Clone)]
pub struct Vertex {
    provider: Arc<Provider>,
}

impl Vertex {
    pub const fn new(provider: Arc<Provider>) -> Self {
        Self { provider }
    }

    pub fn provider(&self) -> &Arc<Provider> {
        &self.provider
    }

    pub async fn generate(
        &self,
        model: &str,
        body: &Value,
        timeout: Duration,
    ) -> Result<Value, ProviderError> {
        self.provider.generate(model, body, timeout).await
    }

    pub fn stream_events(
        &self,
        model: &str,
        body: &Value,
        timeout: Duration,
        pinned: Option<ProviderSnapshot>,
    ) -> EventStream {
        self.provider.stream_events(model, body, timeout, pinned)
    }

    pub async fn stream<F>(
        &self,
        model: &str,
        body: &Value,
        timeout: Duration,
        pinned: Option<ProviderSnapshot>,
        mut on_text: F,
    ) -> Result<Value, ProviderError>
    where
        F: FnMut(&str) + Send,
    {
        let mut events = self.provider.stream_events(model, body, timeout, pinned);
        let mut parts: Vec<Value> = Vec::new();
        while let Some(item) = events.next().await {
            let chunk = item?;
            check(&chunk, model)?;
            let new_parts = content(&chunk)
                .and_then(|c| c.get("parts"))
                .and_then(Value::as_array)
                .cloned()
                .unwrap_or_default();
            let piece = text(Some(&json!({ "parts": &new_parts })));
            parts.extend(new_parts);
            if !piece.is_empty() {
                on_text(&piece);
            }
        }
        Ok(json!({ "role": "model", "parts": parts }))
    }

    pub async fn structured(
        &self,
        req: &StructuredRequest<'_>,
        executor: &dyn ToolExecutor,
    ) -> Result<Value, ProviderError> {
        let mut user_parts = vec![json!({ "text": req.prompt })];
        for image in req.images {
            user_parts.push(json!({
                "inlineData": {
                    "mimeType": "image/jpeg",
                    "data": STANDARD.encode(image),
                }
            }));
        }
        let mut contents = vec![json!({ "role": "user", "parts": user_parts })];
        let allowed_names: BTreeSet<&str> = req
            .tools
            .iter()
            .filter_map(|t| t.get("name").and_then(Value::as_str))
            .collect();

        for round in 0..=2u8 {
            let mut body = Map::new();
            body.insert(
                "systemInstruction".to_owned(),
                json!({ "parts": [{ "text": req.instruction }] }),
            );
            body.insert("contents".to_owned(), Value::Array(contents.clone()));
            body.insert(
                "generationConfig".to_owned(),
                json!({ "responseMimeType": "application/json" }),
            );
            if round < 2 && !req.tools.is_empty() {
                body.insert(
                    "tools".to_owned(),
                    json!([{ "functionDeclarations": req.tools }]),
                );
            }
            let reply = self
                .generate(req.model, &Value::Object(body), req.timeout)
                .await?;
            check(&reply, req.model)?;
            let message = content(&reply).cloned().unwrap_or_else(|| json!({}));
            let calls: Vec<Value> = message
                .get("parts")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .filter_map(|p| p.get("functionCall").cloned())
                .collect();
            if calls.is_empty() {
                let raw = text(Some(&message));
                return extract_json(&raw).ok_or_else(|| {
                    let snippet: String = raw.chars().take(200).collect();
                    ProviderError::new(format!(
                        "Model {} did not return JSON: {snippet}",
                        req.model
                    ))
                });
            }
            let mut responses = Vec::with_capacity(calls.len());
            for call in calls {
                let name = call.get("name").and_then(Value::as_str).unwrap_or("");
                let args = call
                    .get("args")
                    .filter(|v| v.is_object())
                    .cloned()
                    .unwrap_or_else(|| json!({}));
                let result = if allowed_names.contains(name) {
                    executor.run(name, args).await
                } else {
                    json!({ "error": format!("Unknown tool {name}") })
                };
                let mut response = Map::new();
                response.insert("name".to_owned(), Value::String(name.to_owned()));
                response.insert("response".to_owned(), result);
                if let Some(id) = call.get("id") {
                    response.insert("id".to_owned(), id.clone());
                }
                responses.push(json!({ "functionResponse": Value::Object(response) }));
            }
            contents.push(message);
            contents.push(json!({ "role": "user", "parts": responses }));
        }

        Err(ProviderError::new(format!(
            "Model {} kept calling tools.",
            req.model
        )))
    }
}
