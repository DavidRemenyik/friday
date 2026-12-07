use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::Duration;

use friday_setup::config::{LIVE_MODEL, MEMORY_MODEL, WORKER_MODEL};
use serde_json::{Value, json};
use tempfile::TempDir;

use crate::account::SecretString;
use crate::env::Env;
use crate::home::FridayHome;
use crate::model::{self, Vertex};

use super::selftest_mock::{MockMode, spawn_mock};
use super::{
    Backend, DispatchContext, Provider, ProviderConfig, ProviderSettings, ProviderSnapshot,
    build_ordinary_http_client, generate_with_snapshot, stream_events_with_snapshot,
};

fn mock_snapshot(base: &str, backend: Backend, g_key: &str, t_key: &str) -> ProviderSnapshot {
    ProviderSnapshot {
        backend,
        gemini_key: SecretString::new(g_key),
        text_key: SecretString::new(t_key),
        base_url: String::new(),
        chat_model: String::new(),
        fast_model: String::new(),
        live_model: LIVE_MODEL.to_owned(),
        gemini_base: format!("{base}/gemini"),
        gemini_live_base: "ws://127.0.0.1/live".to_owned(),
        openai_base: format!("{base}/openai/v1"),
        openrouter_base: String::new(),
        anthropic_base: format!("{base}/anthropic/v1"),
        endpoint: None,
    }
}

async fn collect_stream(
    ctx: &DispatchContext,
    snap: &ProviderSnapshot,
    prompt: &Value,
    timeout: Duration,
) -> Option<(String, String)> {
    let mut events = stream_events_with_snapshot(ctx, snap, WORKER_MODEL, prompt, timeout);
    let mut out = String::new();
    let mut tool = String::new();
    while let Some(item) = events.next().await {
        let chunk = item.ok()?;
        for part in model::content(&chunk)
            .and_then(|c| c.get("parts"))
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
        {
            if let Some(t) = part.get("text").and_then(Value::as_str)
                && part.get("thought").and_then(Value::as_bool) != Some(true)
            {
                out.push_str(t);
            }
            if let Some(n) = part.pointer("/functionCall/name").and_then(Value::as_str) {
                n.clone_into(&mut tool);
            }
        }
    }
    Some((out, tool))
}

pub(crate) async fn check_mock_http_roundtrips(home: &FridayHome) -> bool {
    let (_guard, base) = if let Some(url) = Env::provider_mock_url() {
        (None, url.trim_end_matches('/').to_owned())
    } else {
        let Some(server) = spawn_mock(MockMode::Providers).await else {
            println!("provider selftest: failed to start mock HTTP server");
            return false;
        };
        let url = format!("http://127.0.0.1:{}", server.addr.port());
        (Some(server), url)
    };
    let Ok(http) = build_ordinary_http_client() else {
        return false;
    };
    let ctx = DispatchContext {
        http,
        account: None,
        user_home: home.path().to_path_buf(),
        cwd: home.path().to_path_buf(),
    };
    let prompt = json!({ "contents": [{ "role": "user", "parts": [{ "text": "hi" }] }] });
    let g_snap = mock_snapshot(&base, Backend::Gemini, "k-gem", "");
    let o_snap = mock_snapshot(&base, Backend::OpenAI, "", "k-oa");
    let a_snap = mock_snapshot(&base, Backend::Anthropic, "", "k-an");
    let timeout = Duration::from_secs(15);
    let (Ok(g_gen), Ok(o_gen), Ok(a_gen)) = (
        generate_with_snapshot(&ctx, &g_snap, MEMORY_MODEL, &prompt, timeout).await,
        generate_with_snapshot(&ctx, &o_snap, MEMORY_MODEL, &prompt, timeout).await,
        generate_with_snapshot(&ctx, &a_snap, MEMORY_MODEL, &prompt, timeout).await,
    ) else {
        println!("provider selftest: mock HTTP generate failed");
        return false;
    };
    if model::text(model::content(&g_gen)) != "gemini-ok"
        || model::text(model::content(&o_gen)) != "openai-ok"
        || model::text(model::content(&a_gen)) != "anthropic-ok"
    {
        println!("provider selftest: mock generate mismatch");
        return false;
    }
    let (Some(gs), Some(os), Some(as_)) = (
        collect_stream(&ctx, &g_snap, &prompt, timeout).await,
        collect_stream(&ctx, &o_snap, &prompt, timeout).await,
        collect_stream(&ctx, &a_snap, &prompt, timeout).await,
    ) else {
        println!("provider selftest: mock stream failed");
        return false;
    };
    if gs.0 != "gemini-stream"
        || os.0 != "openai-stream"
        || os.1 != "open_app"
        || as_.0 != "anthropic-stream"
        || as_.1 != "open_app"
    {
        println!("provider selftest: mock stream mismatch");
        return false;
    }
    println!(
        "provider selftest: live mock HTTP round-trips PASS (Gemini, OpenAI, Anthropic generate + SSE stream + tool calls)"
    );
    true
}

async fn check_routed_pair(vertex: &Vertex, body: &Value, expected: &str) -> bool {
    let timeout = Duration::from_secs(15);
    let gen_reply = match vertex.generate(WORKER_MODEL, body, timeout).await {
        Ok(r) => r,
        Err(err) => {
            println!("local-routing: generate({expected}) failed: {err}");
            return false;
        }
    };
    let mut heard = String::new();
    let stream_reply = match vertex
        .stream(WORKER_MODEL, body, timeout, None, |piece| {
            heard.push_str(piece);
        })
        .await
    {
        Ok(r) => r,
        Err(err) => {
            println!("local-routing: stream({expected}) failed: {err}");
            return false;
        }
    };
    if heard != expected {
        println!("local-routing: heard={heard:?} expected={expected:?}");
        return false;
    }
    for content_val in [model::content(&gen_reply), Some(&stream_reply)] {
        let calls: Vec<&Value> = content_val
            .and_then(|c| c.get("parts"))
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter_map(|p| p.get("functionCall"))
            .collect();
        if model::text(content_val) != expected
            || calls.len() != 1
            || calls
                .first()
                .and_then(|c| c.get("name"))
                .and_then(Value::as_str)
                != Some("remember")
            || calls
                .first()
                .and_then(|c| c.pointer("/args/n"))
                .and_then(Value::as_i64)
                != Some(7)
        {
            return false;
        }
    }
    true
}

pub async fn local_routing_selftest(home: &FridayHome) -> bool {
    let Some(server) = spawn_mock(MockMode::LocalRouting).await else {
        println!("local-routing: failed to start mock HTTP server");
        return false;
    };
    let base = format!("http://127.0.0.1:{}", server.addr.port());
    let Ok(dir) = TempDir::new_in(home.path()) else {
        return false;
    };
    let provider = match Provider::new(ProviderConfig {
        file: dir.path().join("provider.json"),
        env: BTreeMap::new(),
        user_home: dir.path().to_path_buf(),
        cwd: dir.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    }) {
        Ok(p) => Arc::new(p),
        Err(err) => {
            println!("local-routing: Provider::new failed: {err}");
            return false;
        }
    };
    provider.set_settings(ProviderSettings {
        backend: Backend::Custom,
        text_key: SecretString::new("fixture-key"),
        base_url: format!("{base}/saved"),
        chat_model: "saved".to_owned(),
        ..ProviderSettings::default()
    });
    let owner = "selftest-lease";
    if provider
        .set_endpoint(
            &json!({ "url": "https://example.com", "model": "no" }),
            owner,
        )
        .get("error")
        .is_none()
    {
        println!("local-routing: https endpoint was not rejected");
        return false;
    }
    let reg = json!({
        "url": format!("{base}/text"),
        "model": "text",
        "visionURL": format!("{base}/vision"),
        "visionModel": "vision",
    });
    let reg_res = provider.set_endpoint(&reg, owner);
    if reg_res != json!({}) {
        println!("local-routing: register failed: {reg_res}");
        return false;
    }
    let r = provider.readiness();
    if !r.uses_local || !r.uses_speech_session || !r.can_talk || r.can_use_computer_use {
        println!("local-routing: readiness mismatch: {r:?}");
        return false;
    }
    let vertex = Vertex::new(Arc::clone(&provider));
    let text_body = json!({ "contents": [{ "role": "user", "parts": [{ "text": "ping" }] }] });
    let image_body = json!({
        "contents": [{ "role": "user", "parts": [{ "inlineData": { "mimeType": "image/jpeg", "data": "AA==" } }] }]
    });
    if !check_routed_pair(&vertex, &text_body, "text").await
        || !check_routed_pair(&vertex, &image_body, "vision").await
    {
        return false;
    }
    if provider.set_endpoint(&json!({}), owner) != json!({}) || provider.readiness().uses_local {
        println!("local-routing: clear endpoint failed");
        return false;
    }
    let restored = match vertex
        .generate(WORKER_MODEL, &text_body, Duration::from_secs(15))
        .await
    {
        Ok(r) => r,
        Err(err) => {
            println!("local-routing: restored generate failed: {err}");
            return false;
        }
    };
    if model::text(model::content(&restored)) != "saved" {
        println!("local-routing: restored reply mismatch");
        return false;
    }
    println!(
        "local-routing: generate + SSE text/vision, markup tools, and previous authenticated backend PASS"
    );
    true
}
