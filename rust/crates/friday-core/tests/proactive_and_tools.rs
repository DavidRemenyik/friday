#![expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]

mod agent_common;

use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_core::FridayHome;
use friday_core::agent::{AgentNotice, ToolHandlerKind, ToolRegistry};
use friday_core::capture::{ActivityStore, Reading, SnapshotRecord};
use friday_core::chat::{ChatToolRegistry, DefaultChatTools};
use friday_core::proactive::ProactiveService;
use friday_core::voice::{ToolResponse, VoiceEvent, VoiceInput};
use serde_json::{Map, Value, json};

fn call(id: &str, name: &str, args: &Value) -> Map<String, Value> {
    serde_json::from_value(json!({ "id": id, "name": name, "args": args })).unwrap()
}

fn seed_snapshot(home: &FridayHome) {
    let store = ActivityStore::open(home).unwrap();
    let r = Reading {
        app: "Zed".to_owned(),
        title: "lib.rs".to_owned(),
        url: String::new(),
        domain: String::new(),
        content: "Background tool snapshot body".to_owned(),
        focus_role: "text".to_owned(),
        focus_name: String::new(),
    };
    let fp = r.fingerprint();
    assert!(store.record(&SnapshotRecord {
        app: &r.app,
        title: &r.title,
        url: &r.url,
        domain: &r.domain,
        content: &r.content,
        focus_role: &r.focus_role,
        focus_name: &r.focus_name,
        fingerprint: &fp,
        at: 1_800_000_000.0,
        since: None,
        same_content: false,
    }));
}

#[tokio::test(start_paused = true)]
async fn agent_and_chat_dispatch_all_seven_background_tools() {
    for name in [
        "read_snapshots",
        "pause_capture",
        "set_reminder",
        "list_reminders",
        "cancel_reminder",
        "nudge_history",
        "set_briefs",
    ] {
        assert_eq!(
            ToolRegistry::lookup(name),
            Some(ToolHandlerKind::Implemented)
        );
    }

    let h = agent_common::spawn_harness(true, None, None);
    let home = FridayHome::resolve_with(
        Some(&h.memory.root().parent().unwrap().to_string_lossy()),
        None,
    )
    .unwrap();
    seed_snapshot(&home);

    let mut notices = h.agent.subscribe_notices();
    h.agent.start();
    h.factory.ready.store(true, Ordering::Release);
    h.tx.send(VoiceEvent::Ready { resumed: false })
        .await
        .unwrap();
    assert_eq!(
        notices.recv().await.unwrap(),
        AgentNotice::Ready { resumed: false }
    );

    let calls = vec![
        call("t1", "read_snapshots", &json!({ "ids": "1" })),
        call("t2", "pause_capture", &json!({ "minutes": 15 })),
        call(
            "t3",
            "set_reminder",
            &json!({ "text": "Stretch", "in_minutes": 10 }),
        ),
        call("t4", "list_reminders", &json!({})),
        call("t5", "cancel_reminder", &json!({ "text": "Stretch" })),
        call("t6", "nudge_history", &json!({})),
        call(
            "t7",
            "set_briefs",
            &json!({ "morning": true, "morning_time": "08:30" }),
        ),
    ];
    h.tx.send(VoiceEvent::ToolCalls(calls)).await.unwrap();

    let responses: Vec<ToolResponse> = loop {
        tokio::task::yield_now().await;
        if let Some(res) = h
            .factory
            .sent
            .lock()
            .unwrap()
            .iter()
            .find_map(|item| match item {
                VoiceInput::ToolResponses { responses, .. } => Some(responses.clone()),
                _ => None,
            })
        {
            break res;
        }
        tokio::time::advance(Duration::from_millis(5)).await;
    };
    assert_eq!(responses.len(), 7);
    for resp in &responses {
        let val = Value::Object(resp.clone());
        assert_eq!(
            val.pointer("/response/status"),
            Some(&json!("ok")),
            "unexpected: {val}"
        );
    }
    verify_chat_and_nudge(&home, Arc::clone(&h.memory)).await;
}

async fn verify_chat_and_nudge(home: &FridayHome, memory: Arc<friday_core::memory::Memory>) {
    let chat_tools = DefaultChatTools::new(home.clone(), memory, None, None);
    let paused = chat_tools
        .run("pause_capture", json!({ "minutes": 0 }))
        .await;
    assert_eq!(paused.get("status"), Some(&json!("ok")));
    assert_eq!(paused.get("paused"), Some(&json!(false)));

    let proactive = ProactiveService::open(home.clone());
    let delivered = Arc::new(Mutex::new(Vec::new()));
    let sink = Arc::clone(&delivered);
    proactive.set_handlers(
        Arc::new(move |msg| {
            sink.lock()
                .unwrap_or_else(PoisonError::into_inner)
                .push(msg.to_owned());
        }),
        None,
        None,
    );
    assert!(proactive.nudge("Take a break", 1_800_000_000.0));
    let hist = chat_tools
        .run("nudge_history", json!({ "query": "break" }))
        .await;
    assert_eq!(hist.get("status"), Some(&json!("ok")));
    assert!(hist.to_string().contains("Take a break"));
}
