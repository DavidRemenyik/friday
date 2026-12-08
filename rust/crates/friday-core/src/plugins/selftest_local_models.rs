use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::Arc;
use std::time::Duration;

use serde_json::json;

use crate::home::FridayHome;
use crate::model::Vertex;
use crate::provider::Provider;
use crate::settings::Settings;

use super::core_services::{CoreHostConfig, CoreHostServices};
use super::selftest_ext_harness::{
    build_local_listing, install_local_extension, resolve_extensions_repo,
};

pub(super) async fn local_models_selftest(
    home: &FridayHome,
    settings: &Settings,
    args: &[String],
) -> bool {
    let Some(repo) = resolve_extensions_repo(settings, args) else {
        println!("local-models: FAIL pass -extensionsRepo <path> or set FRIDAY_EXTENSIONS_REPO");
        return false;
    };
    let ext = match build_local_listing(&repo, settings, "local-models") {
        Ok(ext) => ext,
        Err(err) => {
            println!("local-models: FAIL {err}");
            return false;
        }
    };
    let Ok(listener) = TcpListener::bind("127.0.0.1:0") else {
        return false;
    };
    let Ok(addr) = listener.local_addr() else {
        return false;
    };
    let server = std::thread::spawn(move || {
        for _ in 0..3 {
            let Ok((mut stream, _)) = listener.accept() else {
                break;
            };
            let mut buf = [0u8; 4096];
            let n = stream.read(&mut buf).unwrap_or(0);
            let req = String::from_utf8_lossy(buf.get(..n).unwrap_or(&[]));
            let body = if req.contains("/v1/models") {
                json!({ "data": [{ "id": "selftest-local" }] }).to_string()
            } else {
                json!({ "choices": [{ "message": { "role": "assistant", "content": "ready" } }] })
                    .to_string()
            };
            let resp = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                body.len(),
                body
            );
            let _wrote = stream.write_all(resp.as_bytes());
        }
    });

    let text_url = format!("http://127.0.0.1:{}/v1", addr.port());
    let runtime_dir = home.join("local-runtime");
    set_selftest_env("FRIDAY_LOCAL_RUNTIME", &runtime_dir.to_string_lossy());
    set_selftest_env("FRIDAY_LOCAL_TEXT_URL", &text_url);
    set_selftest_env("FRIDAY_LOCAL_TEXT_MODEL", "selftest-local");

    let Ok(provider) = Provider::from_home(home, None) else {
        return false;
    };
    let provider = Arc::new(provider);
    let mut rx = provider.subscribe_readiness();
    let services = Arc::new(CoreHostServices::new(CoreHostConfig {
        runtime: tokio::runtime::Handle::current(),
        screen: None,
        input: None,
        provider: Some(Arc::clone(&provider)),
        account: None,
        settings: None,
        on_say: None,
        on_action_status: None,
        on_note: None,
    }));
    let Ok(manager) = install_local_extension(home, services, &ext).await else {
        println!("local-models: FAIL install");
        return false;
    };
    let ready = tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            if provider.endpoint().is_some() {
                return true;
            }
            if rx.changed().await.is_err() {
                return false;
            }
        }
    })
    .await
    .unwrap_or(false);

    let reply_ok = if ready {
        let vertex = Vertex::new(Arc::clone(&provider));
        let body =
            json!({ "contents": [{ "role": "user", "parts": [{ "text": "Reply: ready" }] }] });
        vertex
            .generate("selftest-local", &body, Duration::from_secs(10))
            .await
            .is_ok_and(|v| v.to_string().contains("ready"))
    } else {
        false
    };
    let _uninstalled = manager.uninstall("local-models");
    let cleared = provider.endpoint().is_none();
    let _joined = server.join();
    remove_selftest_env("FRIDAY_LOCAL_RUNTIME");
    remove_selftest_env("FRIDAY_LOCAL_TEXT_URL");
    remove_selftest_env("FRIDAY_LOCAL_TEXT_MODEL");
    println!("local-models: ready={ready} reply_ok={reply_ok} cleared={cleared}");
    ready && reply_ok && cleared
}

fn set_selftest_env(key: &str, val: &str) {
    // SAFETY: [Category 2 — Data Race] Selftest executes in its own single-purpose CLI process.
    unsafe { std::env::set_var(key, val) };
}

fn remove_selftest_env(key: &str) {
    // SAFETY: [Category 2 — Data Race] Selftest executes in its own single-purpose CLI process.
    unsafe { std::env::remove_var(key) };
}
