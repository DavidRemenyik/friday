use std::future::Future;
use std::pin::Pin;
use std::time::Duration;

use serde_json::Value;

use crate::model::{NoopToolExecutor, StructuredRequest, Vertex};

pub type StructuredFuture<'a> = Pin<Box<dyn Future<Output = Result<Value, String>> + Send + 'a>>;

pub trait StructuredModel: Send + Sync {
    fn structured<'a>(
        &'a self,
        model: &'a str,
        instruction: &'a str,
        prompt: &'a str,
        timeout: Duration,
    ) -> StructuredFuture<'a>;
}

#[derive(Debug, Clone)]
pub struct VertexStructuredModel {
    vertex: Vertex,
}

impl VertexStructuredModel {
    pub const fn new(vertex: Vertex) -> Self {
        Self { vertex }
    }
}

impl StructuredModel for VertexStructuredModel {
    fn structured<'a>(
        &'a self,
        model: &'a str,
        instruction: &'a str,
        prompt: &'a str,
        timeout: Duration,
    ) -> StructuredFuture<'a> {
        Box::pin(async move {
            let mut req = StructuredRequest::new(model, instruction, prompt);
            req.timeout = timeout;
            self.vertex
                .structured(&req, &NoopToolExecutor)
                .await
                .map_err(|err| err.to_string())
        })
    }
}
