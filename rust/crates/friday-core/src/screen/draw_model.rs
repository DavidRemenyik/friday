use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use friday_setup::config::DRAW_MODEL;
use serde_json::{Value, json};

use crate::FridayError;
use crate::agent::AgentFuture;
use crate::provider::{Provider, stream_events_with_snapshot};

#[derive(Debug, Clone)]
pub struct InkSessionConfig {
    pub canvas_width: u32,
    pub canvas_height: u32,
    pub ink_hex: String,
    pub spoken: bool,
    pub brightness: Option<(u32, u32, Vec<u8>)>,
}

pub trait InkSink: Send + Sync + std::fmt::Debug {
    fn is_available(&self) -> bool;
    fn begin(&self, config: InkSessionConfig) -> bool;
    fn feed(&self, program: &str, done: bool);
    fn line_start(&self, index: usize);
    fn line_end(&self, index: usize);
    fn finish(&self);
    fn clear(&self);
    fn wait_lines(&self, timeout: Duration) -> AgentFuture<'_, Vec<String>>;
    fn wait_done(&self, timeout: Duration) -> AgentFuture<'_, Option<Vec<String>>>;
    fn snapshot(&self, path: &Path) -> AgentFuture<'_, bool>;
}

pub trait DrawModel: Send + Sync + std::fmt::Debug {
    fn model_name(&self) -> String;
    fn stream_program<'a>(
        &'a self,
        system_prompt: String,
        request: String,
        square_jpeg_b64: String,
        on_chunk: Box<dyn FnMut(&str) + Send + 'a>,
    ) -> AgentFuture<'a, Result<(), FridayError>>;
}

#[derive(Debug)]
pub struct ProviderDrawModel {
    provider: Arc<Provider>,
}

impl ProviderDrawModel {
    pub fn new(provider: Arc<Provider>) -> Self {
        Self { provider }
    }
}

impl DrawModel for ProviderDrawModel {
    fn model_name(&self) -> String {
        DRAW_MODEL.to_owned()
    }

    fn stream_program<'a>(
        &'a self,
        system_prompt: String,
        request: String,
        square_jpeg_b64: String,
        mut on_chunk: Box<dyn FnMut(&str) + Send + 'a>,
    ) -> AgentFuture<'a, Result<(), FridayError>> {
        Box::pin(async move {
            let ctx = self.provider.dispatch_context();
            let snap = self.provider.snapshot();
            let body = json!({
                "systemInstruction": { "parts": [{ "text": system_prompt }] },
                "generationConfig": { "thinkingConfig": { "thinkingLevel": "LOW" } },
                "contents": [{
                    "role": "user",
                    "parts": [
                        { "text": request },
                        { "inlineData": { "mimeType": "image/jpeg", "data": square_jpeg_b64 } }
                    ]
                }]
            });
            let mut stream = stream_events_with_snapshot(
                &ctx,
                &snap,
                DRAW_MODEL,
                &body,
                Duration::from_secs(90),
            );
            while let Some(item) = stream.next().await {
                let chunk = item.map_err(|err| FridayError::new(err.to_string()))?;
                if let Some(parts) = chunk
                    .pointer("/candidates/0/content/parts")
                    .and_then(Value::as_array)
                {
                    for part in parts {
                        if let Some(text) = part.get("text").and_then(Value::as_str) {
                            on_chunk(text);
                        }
                    }
                }
            }
            Ok(())
        })
    }
}
