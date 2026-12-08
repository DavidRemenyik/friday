use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::task::JoinHandle;

use crate::account::{Account, SecretString};
use crate::home::FridayHome;
use crate::memory::Memory;
use crate::model::Vertex;
use crate::provider::{Backend, Provider, ProviderConfig, ProviderSettings};
use crate::settings::Settings;

use super::ports::{VertexWriterModel, WriterModel, WriterModelInput};
use super::types::WriterError;

type HandlerFn = Box<dyn Fn(&Value) -> Result<Value, WriterError> + Send + Sync>;

#[derive(Default)]
pub(super) struct ScriptedWriterModel {
    handler: Mutex<Option<HandlerFn>>,
    pub(super) last_payload: Mutex<Option<Value>>,
}

impl std::fmt::Debug for ScriptedWriterModel {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ScriptedWriterModel")
            .finish_non_exhaustive()
    }
}

impl ScriptedWriterModel {
    pub(super) fn set<F>(&self, handler: F)
    where
        F: Fn(&Value) -> Result<Value, WriterError> + Send + Sync + 'static,
    {
        *self.handler.lock().unwrap_or_else(PoisonError::into_inner) = Some(Box::new(handler));
    }

    pub(super) fn last_payload(&self) -> Option<Value> {
        self.last_payload
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }
}

impl WriterModel for ScriptedWriterModel {
    fn generate(
        &self,
        input: WriterModelInput,
    ) -> super::ports::WriterFuture<'_, Result<Value, WriterError>> {
        let parsed: Value = serde_json::from_str(&input.prompt).unwrap_or_else(|_| json!({}));
        *self
            .last_payload
            .lock()
            .unwrap_or_else(PoisonError::into_inner) = Some(parsed.clone());
        let outcome = self
            .handler
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .as_ref()
            .map_or_else(
                || Err(WriterError::Model("no scripted handler".to_owned())),
                |f| f(&parsed),
            );
        Box::pin(async move { outcome })
    }
}

pub(super) async fn build_live_or_mock_model(
    home: &FridayHome,
    settings: &Arc<Settings>,
    memory: &Arc<Memory>,
    require_live: bool,
) -> Option<(Arc<VertexWriterModel>, Option<JoinHandle<()>>)> {
    let account = Account::from_home_and_settings(home, Arc::clone(settings)).ok();
    let provider = Provider::from_home(home, account.map(Arc::new)).ok();
    if let Some(provider) = provider
        && provider.readiness().is_ready
    {
        let vertex = Vertex::new(Arc::new(provider));
        return Some((
            Arc::new(VertexWriterModel::new(
                vertex,
                home.clone(),
                Arc::clone(memory),
            )),
            None,
        ));
    }
    if require_live {
        eprintln!("writer live: Friday Cloud account or API key not ready in FRIDAY_HOME");
        return None;
    }
    let (base_url, handle) = spawn_mock_gemini_writer().await?;
    let provider = Provider::new(ProviderConfig {
        file: home.join("provider-writer-selftest.json"),
        env: BTreeMap::new(),
        user_home: home.path().to_path_buf(),
        cwd: home.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    })
    .ok()?;
    provider.set_settings(ProviderSettings {
        backend: Backend::Custom,
        base_url,
        text_key: SecretString::new("writer-selftest-key"),
        chat_model: "writer-selftest".to_owned(),
        fast_model: "writer-selftest".to_owned(),
        ..ProviderSettings::default()
    });
    let vertex = Vertex::new(Arc::new(provider));
    Some((
        Arc::new(VertexWriterModel::new(
            vertex,
            home.clone(),
            Arc::clone(memory),
        )),
        Some(handle),
    ))
}

async fn spawn_mock_gemini_writer() -> Option<(String, JoinHandle<()>)> {
    let listener = TcpListener::bind("127.0.0.1:0").await.ok()?;
    let addr = listener.local_addr().ok()?;
    let handle = tokio::spawn(async move {
        while let Ok((mut stream, _)) = listener.accept().await {
            let _task = tokio::spawn(async move {
                let mut buf = vec![0u8; 32_768];
                let n = stream.read(&mut buf).await.unwrap_or(0);
                if n == 0 {
                    return;
                }
                let reply = json!({
                    "choices": [{
                        "message": {
                            "role": "assistant",
                            "content": "{\"operation\":\"replace\",\"text\":\"I can meet tomorrow at 3 if that works for you.\"}"
                        }
                    }]
                })
                .to_string();
                let response = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{reply}",
                    reply.len()
                );
                let _written = stream.write_all(response.as_bytes()).await;
            });
        }
    });
    Some((format!("http://{addr}/v1"), handle))
}
