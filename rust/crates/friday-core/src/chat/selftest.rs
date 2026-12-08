use std::collections::BTreeMap;
use std::sync::Arc;
use std::sync::atomic::AtomicUsize;

use tokio::sync::Notify;

use crate::account::{Account, SecretString};
use crate::home::FridayHome;
use crate::memory::Memory;
use crate::model::Vertex;
use crate::provider::{Backend, Provider, ProviderConfig, ProviderSettings};
use crate::settings::Settings;

use super::selftest_mock::{MockState, spawn_mock_openai};
use super::{ChatRole, ChatService};

async fn run_live_cloud(home: &FridayHome, settings: &Arc<Settings>) -> bool {
    let Ok(account) = Account::from_home_and_settings(home, Arc::clone(settings)) else {
        eprintln!("chat live selftest: failed to load account");
        return false;
    };
    let account = Arc::new(account);
    let Ok(provider) = Provider::from_home(home, Some(account)) else {
        eprintln!("chat live selftest: failed to create provider");
        return false;
    };
    let vertex = Vertex::new(Arc::new(provider));
    let memory = Arc::new(Memory::new(home.path()));
    let service = ChatService::new(home.clone(), Arc::clone(settings), vertex, memory, None);
    let snap = service
        .send_and_wait(
            "What is seven times six? Answer in one short sentence, then add a short markdown tip on reverting a git file with a ### heading, two bullets, and a short ```sh code block.",
            true,
        )
        .await;
    let answer = snap
        .chat
        .messages
        .iter()
        .rev()
        .find(|m| m.role == ChatRole::Friday)
        .map_or("", |m| m.text.as_str());
    println!("chat live answer: {answer}");
    let saved = snap.summaries.iter().any(|s| s.id == snap.chat.id);
    answer.contains("42") && snap.failure.is_none() && saved
}

pub async fn selftest(home: &FridayHome, settings: &Arc<Settings>, args: &[String]) -> bool {
    if args.iter().any(|a| a == "--live") {
        return run_live_cloud(home, settings).await;
    }

    let state = Arc::new(MockState {
        turn_count: AtomicUsize::new(0),
        saw_unavailable_tool: std::sync::Mutex::new(false),
        saw_guide_tool: std::sync::Mutex::new(false),
        hold_cancel_turn: Notify::new(),
        cancel_turn_started: Notify::new(),
    });
    let Some((base_url, server_handle)) = spawn_mock_openai(Arc::clone(&state)).await else {
        eprintln!("chat selftest: failed to start mock HTTP server");
        return false;
    };
    let _stop = scopeguard::guard(server_handle, |h| h.abort());

    let Ok(provider) = Provider::new(ProviderConfig {
        file: home.join("provider-chat-selftest.json"),
        env: BTreeMap::new(),
        user_home: home.path().to_path_buf(),
        cwd: home.path().to_path_buf(),
        omo_google_key: None,
        account: None,
    }) else {
        return false;
    };
    provider.set_settings(ProviderSettings {
        backend: Backend::Custom,
        base_url,
        text_key: SecretString::new("selftest-key"),
        chat_model: "selftest-chat".to_owned(),
        fast_model: "selftest-fast".to_owned(),
        ..ProviderSettings::default()
    });

    let vertex = Vertex::new(Arc::new(provider));
    let memory = Arc::new(Memory::new(home.path()));
    let service = Arc::new(ChatService::new(
        home.clone(),
        Arc::clone(settings),
        vertex,
        memory,
        None,
    ));

    let snap = service
        .send_and_wait(
            "What is seven times six? Check the guide and open apps.",
            true,
        )
        .await;
    let answer = snap
        .chat
        .messages
        .iter()
        .rev()
        .find(|m| m.role == ChatRole::Friday)
        .map_or("", |m| m.text.as_str());
    let saved = snap.summaries.iter().any(|s| s.id == snap.chat.id);
    let saw_unavail = state.saw_unavailable_tool.lock().is_ok_and(|g| *g);
    let saw_guide = state.saw_guide_tool.lock().is_ok_and(|g| *g);

    let first_chat_id = snap.chat.id.clone();
    let _transcript = service.new_chat();
    let after_new = service.snapshot();
    let new_chat_ok = after_new.chat.id != first_chat_id
        && after_new.chat.messages.is_empty()
        && after_new.summaries.iter().any(|s| s.id == first_chat_id);

    let svc_cancel = Arc::clone(&service);
    let cancel_task =
        tokio::spawn(async move { svc_cancel.send_and_wait("CANCEL_ME", false).await });
    state.cancel_turn_started.notified().await;
    service.cancel();
    state.hold_cancel_turn.notify_one();
    let cancel_ok = cancel_task
        .await
        .is_ok_and(|s| !s.replying && s.failure.is_none());

    println!(
        "chat: answer={answer:?} saved={saved} guide={saw_guide} unavail={saw_unavail} new_chat={new_chat_ok} cancel={cancel_ok}"
    );
    answer.contains("42")
        && snap.failure.is_none()
        && saved
        && saw_guide
        && saw_unavail
        && new_chat_ok
        && cancel_ok
}
