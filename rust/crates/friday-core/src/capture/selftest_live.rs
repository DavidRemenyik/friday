use std::collections::HashSet;
use std::fs;
use std::sync::Arc;
use std::time::Duration;

use serde_json::Value;

use crate::chronicle::search_activity;
use crate::home::FridayHome;
use crate::proactive::time::new_uuid_v4;

use super::live_fixture::{spawn_editor_fixture, spawn_folder_fixture, spawn_password_fixture};
use super::selftest::store_report;
use super::{CaptureService, platform_activity_source};

pub async fn live_selftest(home: &FridayHome) -> bool {
    let Some(source) = platform_activity_source() else {
        println!("capture-live: no native ActivitySource on this OS");
        return false;
    };
    if !source.session().unlocked {
        println!("capture-live: requires an unlocked desktop session");
        return false;
    }
    let Ok(service) = CaptureService::new(home.clone(), source) else {
        println!("capture-live: could not open CaptureService");
        return false;
    };
    let service = Arc::new(service);
    let short_id: String = new_uuid_v4().chars().take(8).collect();
    let fixture_name = format!("Friday Capture Fixture {short_id}");
    let body = "Capture verification with synthetic activity.\n\
                TODO: Audit the fixture snapshots tomorrow.\n\
                I committed to sending the capture verification report Friday.";
    let (editor, folder) = match spawn_editor_fixture(home, &fixture_name, body) {
        Ok(pair) => pair,
        Err(err) => {
            println!("capture-live: {err}");
            return false;
        }
    };
    let _remove_dir = scopeguard::guard(folder.clone(), |dir| {
        let _removed = fs::remove_dir_all(dir);
    });
    service.start(None, Some(fixture_name.clone()));
    let _stop = scopeguard::guard(Arc::clone(&service), |svc| svc.stop());

    let editor_hits = wait_for_captures(&service, 1, 2).await;
    println!("capture-live: editor fixture captures observed={editor_hits}");
    editor.stop();

    let Ok(folder_win) = spawn_folder_fixture(&fixture_name, &folder) else {
        println!("capture-live: folder fixture failed to launch");
        return false;
    };
    let folder_hits = wait_for_captures(&service, 2, 2).await;
    println!("capture-live: folder fixture captures observed={folder_hits}");
    folder_win.stop();

    let secret = "TopSecretPassphrase999";
    let mut secret_leaked = false;
    if let Ok(pw_win) = spawn_password_fixture(&fixture_name, secret) {
        tokio::time::sleep(Duration::from_millis(2_200)).await;
        pw_win.stop();
        secret_leaked = !service
            .store()
            .rows(
                "SELECT snapshot_id FROM snapshots WHERE content LIKE ?1",
                [format!("%{secret}%")],
            )
            .is_empty();
        println!("capture-live: password fixture leaked={secret_leaked}");
    }

    service.stop();
    let reported = store_report(service.store());
    let fts_hits = search_activity(home, &fixture_name, 1)
        .get("snapshots")
        .and_then(Value::as_array)
        .map_or(0, Vec::len);
    println!("capture-live: fts_hits={fts_hits} secret_leaked={secret_leaked}");
    reported && fts_hits >= 2 && !secret_leaked
}

async fn wait_for_captures(service: &CaptureService, min_apps: usize, min_sightings: i64) -> usize {
    for _ in 0..16 {
        tokio::time::sleep(Duration::from_millis(500)).await;
        let rows = service.store().rows(
            "SELECT app, sighting_count FROM snapshots",
            std::iter::empty::<i64>(),
        );
        let apps: HashSet<&str> = rows
            .iter()
            .filter_map(|r| r.get("app").and_then(Value::as_str))
            .collect();
        let max_sight = rows
            .iter()
            .filter_map(|r| r.get("sighting_count").and_then(Value::as_i64))
            .max()
            .unwrap_or(0);
        if apps.len() >= min_apps && max_sight >= min_sightings {
            return rows.len();
        }
    }
    service
        .store()
        .rows(
            "SELECT snapshot_id FROM snapshots",
            std::iter::empty::<i64>(),
        )
        .len()
}
