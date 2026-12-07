use std::sync::Arc;
use std::time::Duration;

use serde_json::Value;

use crate::memory::error::MemoryError;
use crate::memory::model::{MemoryModel, ModelFuture};
use crate::model::{DEFAULT_TIMEOUT, Vertex};
use crate::provider::Provider;

#[derive(Debug, Clone)]
pub struct VertexMemoryModel {
    vertex: Vertex,
    timeout: Duration,
}

impl VertexMemoryModel {
    pub const fn new(vertex: Vertex) -> Self {
        Self {
            vertex,
            timeout: DEFAULT_TIMEOUT,
        }
    }

    pub const fn from_provider(provider: Arc<Provider>) -> Self {
        Self::new(Vertex::new(provider))
    }

    #[must_use]
    pub const fn with_timeout(mut self, timeout: Duration) -> Self {
        self.timeout = timeout;
        self
    }
}

impl MemoryModel for VertexMemoryModel {
    fn generate<'a>(&'a self, model: &'a str, body: Value) -> ModelFuture<'a> {
        let timeout = self.timeout;
        Box::pin(async move {
            self.vertex
                .generate(model, &body, timeout)
                .await
                .map_err(|err| MemoryError::Model(err.to_string()))
        })
    }
}
