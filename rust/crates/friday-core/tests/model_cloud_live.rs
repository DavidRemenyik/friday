use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use friday_core::account::Account;
use friday_core::home::FridayHome;
use friday_core::memory::{Memory, VertexMemoryModel};
use friday_core::model::{self, NoopToolExecutor, StructuredRequest, Vertex};
use friday_core::provider::{Backend, Provider, ProviderConfig, ProviderSettings};
use friday_core::settings::Settings;
use friday_setup::config::MEMORY_MODEL;
use serde_json::json;

type TestResult = Result<(), Box<dyn std::error::Error>>;

async fn check_generate_and_stream(vertex: &Vertex, timeout: Duration) -> TestResult {
    let t0 = Instant::now();
    let gen_reply = vertex
        .generate(
            MEMORY_MODEL,
            &json!({
                "contents": [{ "role": "user", "parts": [{ "text": "Reply with OK." }] }],
                "generationConfig": { "maxOutputTokens": 16 }
            }),
            timeout,
        )
        .await?;
    let gen_text = model::text(model::content(&gen_reply));
    println!(
        "CLOUD_PROOF generate: status=OK model={} elapsed_ms={} reply_len={}",
        MEMORY_MODEL,
        t0.elapsed().as_millis(),
        gen_text.len()
    );
    assert_ne!(gen_text.trim(), "");

    let t1 = Instant::now();
    let mut chunks: usize = 0;
    let mut streamed = String::new();
    let _stream_msg = vertex
        .stream(
            MEMORY_MODEL,
            &json!({
                "contents": [{ "role": "user", "parts": [{ "text": "Count from 1 to 3." }] }],
                "generationConfig": { "maxOutputTokens": 32 }
            }),
            timeout,
            None,
            |piece| {
                chunks = chunks.saturating_add(1);
                streamed.push_str(piece);
            },
        )
        .await?;
    println!(
        "CLOUD_PROOF stream: status=OK model={} elapsed_ms={} chunks={} reply_len={}",
        MEMORY_MODEL,
        t1.elapsed().as_millis(),
        chunks,
        streamed.len()
    );
    assert_ne!(streamed.trim(), "");
    Ok(())
}

#[tokio::test]
#[ignore = "requires scratch FRIDAY_HOME with signed-in account.json"]
async fn real_friday_cloud_generate_stream_structured_and_memory_learn() -> TestResult {
    let home = FridayHome::resolve_scratch()?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let account = Arc::new(Account::from_home_and_settings(
        &home,
        Arc::clone(&settings),
    )?);
    assert!(account.state().is_sealed_gateway());
    assert!(account.is_signed_in());

    let provider = Arc::new(Provider::new(ProviderConfig {
        file: home.join("provider.json"),
        env: BTreeMap::new(),
        user_home: home.path().to_path_buf(),
        cwd: home.path().to_path_buf(),
        omo_google_key: None,
        account: Some(Arc::clone(&account)),
    })?);
    provider.set_settings(ProviderSettings {
        backend: Backend::Cloud,
        ..ProviderSettings::default()
    });
    let vertex = Vertex::new(Arc::clone(&provider));
    check_generate_and_stream(&vertex, Duration::from_secs(60)).await?;

    let t2 = Instant::now();
    let req = StructuredRequest::new(
        MEMORY_MODEL,
        "Return a JSON object with keys ok (boolean) and count (integer).",
        "Set ok to true and count to 3.",
    );
    let structured = vertex.structured(&req, &NoopToolExecutor).await?;
    println!(
        "CLOUD_PROOF structured: status=OK model={} elapsed_ms={} reply_len={}",
        MEMORY_MODEL,
        t2.elapsed().as_millis(),
        structured.to_string().len()
    );
    assert!(structured.is_object());

    let t3 = Instant::now();
    let memory = Memory::new(home.path());
    let mem_model = VertexMemoryModel::from_provider(provider);
    memory
        .learn(
            &mem_model,
            "I always prefer dark mode and writing Rust in Zed on weekdays.",
            "Got it — dark mode and Rust in Zed on weekdays.",
            &[],
        )
        .await;
    memory.flush_git();
    let inbox_count = memory
        .all_notes()
        .iter()
        .filter(|n| n.id.starts_with("inbox/"))
        .count();
    println!(
        "CLOUD_PROOF memory_learn: status=OK model={} elapsed_ms={} inbox_notes={}",
        MEMORY_MODEL,
        t3.elapsed().as_millis(),
        inbox_count
    );
    Ok(())
}
