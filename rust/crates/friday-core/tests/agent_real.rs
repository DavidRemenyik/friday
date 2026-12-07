#![cfg(target_os = "macos")]

use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::Duration;

use friday_core::agent::{AgentConfig, AgentDeps, AgentHandle, AgentNotice, LiveSessionFactory};
use friday_core::memory::Memory;
use friday_core::{Account, FridayHome, Settings};
use friday_setup::platform::Platform;

#[tokio::test(flavor = "multi_thread")]
#[ignore = "Mac-only real cloud probe; requires an isolated signed-in FRIDAY_HOME"]
async fn real_agent_text_turn_through_friday_cloud() -> Result<(), String> {
    let home = FridayHome::resolve_scratch().map_err(|e| e.to_string())?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new()).map_err(|e| e.to_string())?);
    let account = Arc::new(
        Account::from_home_and_settings(&home, Arc::clone(&settings)).map_err(|e| e.to_string())?,
    );
    if !account.is_signed_in() || !account.state().is_sealed_gateway() {
        return Err("signed-in sealed gateway required".to_owned());
    }
    let memory = Arc::new(Memory::new(home.path()));
    let factory = Arc::new(LiveSessionFactory::new(account, None));
    let agent = AgentHandle::spawn(
        AgentConfig::headless(Platform::Mac),
        AgentDeps::headless(settings, memory, factory),
    );
    let mut notices = agent.subscribe_notices();
    agent.start();
    tokio::time::timeout(Duration::from_secs(15), async {
        loop {
            if let Ok(AgentNotice::Ready { .. }) = notices.recv().await {
                break;
            }
        }
    })
    .await
    .map_err(|_| "agent did not reach Ready".to_owned())?;

    agent.say("Reply with just the word ready.");
    let reply = tokio::time::timeout(Duration::from_secs(20), async {
        loop {
            match notices.recv().await {
                Ok(AgentNotice::Exchange { user, assistant }) => return Ok((user, assistant)),
                Ok(AgentNotice::Failed(err)) => return Err(format!("agent failed: {err}")),
                Ok(_) => {}
                Err(err) => return Err(format!("notice stream error: {err}")),
            }
        }
    })
    .await
    .map_err(|_| "reply deadline exceeded".to_owned())??;
    let metrics = agent.metrics().await;
    agent.end("real probe done");
    agent.shutdown().await;
    println!(
        "AGENT_REAL_PROOF status=OK audio_bytes={} transcript_len={}",
        metrics.audio_bytes_received,
        reply.1.chars().count()
    );
    if metrics.audio_bytes_received == 0 || reply.1.trim().is_empty() {
        return Err("empty audio or transcript".to_owned());
    }
    Ok(())
}
