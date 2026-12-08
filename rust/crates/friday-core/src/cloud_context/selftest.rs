use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::sync::Arc;
use std::time::Duration;

use friday_cloud::SealedService;
use serde_json::{Value, json};
use url::Url;

use crate::account::{
    Account, AccountConfig, CloudRequest, SealedTransport, SystemClock, TokenExchanger,
};
use crate::home::FridayHome;
use crate::memory::Memory;
use crate::settings::Settings;

use super::CloudContext;
use super::crypto::{file_id, saved_file_path, store_saved_file};
use super::selftest_checks::verify_chats_prefs_tasks_and_erase;
use super::selftest_server::{TEST_DIGEST, start_mock_context};

const TEST_UID: &str = "selftestuid";
const TEST_IDENTITY: &str = "test:selftestuid:selftest@example.invalid";

pub async fn selftest(home: &FridayHome) -> bool {
    match run_selftest(home).await {
        Ok(()) => true,
        Err(err) => {
            eprintln!("cloud-context selftest failed: {err}");
            false
        }
    }
}

async fn run_selftest(home: &FridayHome) -> Result<(), String> {
    let server = start_mock_context(TEST_UID).await?;
    let base = Url::parse(&server.base_url).map_err(|e| e.to_string())?;
    let jwks = Url::parse(&format!("{}/test/jwks", server.base_url)).map_err(|e| e.to_string())?;
    let digests = BTreeSet::from([TEST_DIGEST.to_owned()]);
    let sealed =
        SealedTransport::with_services(vec![SealedService::new(base.clone(), digests)], Some(jwks))
            .map_err(|e| e.to_string())?;
    let settings = Arc::new(
        Settings::load(
            home,
            BTreeMap::from([
                ("contextURL".to_owned(), server.base_url.clone()),
                ("contextTestIdentity".to_owned(), TEST_IDENTITY.to_owned()),
            ]),
        )
        .map_err(|e| e.to_string())?,
    );
    let account = Arc::new(Account::with_config(
        Arc::clone(&settings),
        AccountConfig {
            file: home.join("account.json"),
            test_overrides: true,
            sealed,
            token_exchanger: TokenExchanger::default_firebase().map_err(|e| e.to_string())?,
            clock: Arc::new(SystemClock),
            on_change: None,
        },
    ));
    let memory = Arc::new(Memory::new(home.path()));
    let mut cloud = CloudContext::new(
        home,
        Arc::clone(&settings),
        Arc::clone(&account),
        Arc::clone(&memory),
    );
    let marker = "cloudcheck42";
    let writer = verify_memory_round_trip(&mut cloud, &account, &memory, &base, marker).await?;
    verify_saved_files(
        &mut cloud,
        &account,
        &memory,
        &base,
        &server.base_url,
        &writer,
        marker,
    )
    .await?;
    verify_chats_prefs_tasks_and_erase(&mut cloud, &account, &server, marker).await
}

async fn verify_memory_round_trip(
    cloud: &mut CloudContext,
    account: &Account,
    memory: &Memory,
    base: &Url,
    marker: &str,
) -> Result<String, String> {
    let client = account.sealed().cloud().client();
    memory.add(
        "fact",
        &format!("The {marker} record reached the cloud."),
        None,
        false,
    );
    cloud
        .sync()
        .await
        .map_err(|e| format!("initial sync: {e}"))?;
    let reader = cloud
        .create_token("selftest read", false)
        .await
        .map_err(|e| e.to_string())?;
    let recalled = mcp_call(
        client,
        base,
        &reader,
        "friday_recall",
        json!({ "query": marker }),
    )
    .await?;
    if !recalled.contains(marker) {
        return Err("friday_recall over /mcp did not return synced memory".to_owned());
    }
    let remote_note = format!("Remote {marker} note from an agent.");
    let writer = cloud
        .create_token("selftest write", true)
        .await
        .map_err(|e| e.to_string())?;
    let _saved = mcp_call(
        client,
        base,
        &writer,
        "friday_remember",
        json!({ "text": remote_note }),
    )
    .await?;
    cloud
        .sync()
        .await
        .map_err(|e| format!("pull remember sync: {e}"))?;
    if !memory
        .search(marker, 20)
        .iter()
        .any(|n| n.text == remote_note)
    {
        return Err("friday_remember note was not merged into local memory".to_owned());
    }
    Ok(writer)
}

async fn verify_saved_files(
    cloud: &mut CloudContext,
    account: &Account,
    memory: &Memory,
    base: &Url,
    base_url: &str,
    writer: &str,
    marker: &str,
) -> Result<(), String> {
    let photo = format!("{marker} photo").into_bytes();
    let photo_id = store_saved_file(memory.root(), &photo, "jpg").map_err(|e| e.to_string())?;
    cloud
        .sync()
        .await
        .map_err(|e| format!("photo upload sync: {e}"))?;
    let fetched_photo = account
        .context_request(
            &CloudRequest::get(
                &format!("context/files/{photo_id}"),
                Duration::from_secs(10),
            ),
            false,
        )
        .await
        .map_err(|e| format!("fetch uploaded photo: {e}"))?;
    if fetched_photo != photo {
        return Err("uploaded photo bytes did not match".to_owned());
    }
    let voice = format!("{marker} voice note").into_bytes();
    let voice_id = file_id(&voice);
    let client = account.sealed().cloud().client();
    let put_status = client
        .put(format!("{base_url}/v1/context/files/{voice_id}"))
        .header("Authorization", format!("Bearer {writer}"))
        .body(voice.clone())
        .send()
        .await
        .map_err(|e| e.to_string())?
        .status()
        .as_u16();
    if put_status != 200 {
        return Err(format!("agent file upload failed ({put_status})"));
    }
    let _saved2 = mcp_call(
        client,
        base,
        writer,
        "friday_remember",
        json!({ "text": format!("A {marker} voice note about the trip."), "collection": "Voice notes", "file": voice_id }),
    )
    .await?;
    cloud
        .sync()
        .await
        .map_err(|e| format!("voice download sync: {e}"))?;
    let local_voice = saved_file_path(memory.root(), &voice_id)
        .and_then(|p| fs::read(p).ok())
        .ok_or_else(|| "agent-uploaded file did not land locally".to_owned())?;
    if local_voice != voice {
        return Err("downloaded voice file bytes mismatch".to_owned());
    }
    Ok(())
}

async fn mcp_call(
    client: &reqwest::Client,
    base: &Url,
    token: &str,
    tool: &str,
    args: Value,
) -> Result<String, String> {
    let resp = client
        .post(format!("{base}mcp"))
        .header("Authorization", format!("Bearer {token}"))
        .json(&json!({
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": { "name": tool, "arguments": args }
        }))
        .send()
        .await
        .map_err(|e| e.to_string())?;
    let status = resp.status().as_u16();
    let text = resp.text().await.map_err(|e| e.to_string())?;
    if status != 200 {
        return Err(format!("{tool} over /mcp failed ({status}): {text}"));
    }
    Ok(text)
}
