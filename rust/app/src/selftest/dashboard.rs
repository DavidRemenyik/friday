use std::sync::Arc;

use friday_core::account::Account;
use friday_core::capture::CaptureSettings;
use friday_core::selftest::SelftestContext;

use super::dashboard_seed::{ALL_PAGES, seed_scratch_state};
use crate::dashboard::DashboardState;
use crate::dashboard::commands_account::build_account_snapshot;
use crate::dashboard::commands_agents::build_agents_snapshot;
use crate::dashboard::commands_connections::build_connections_snapshot;
use crate::dashboard::commands_core::{
    build_home_snapshot, build_reminders_snapshot, build_timeline_snapshot,
};
use crate::dashboard::commands_friday::{
    apply_appearance_update, build_appearance_snapshot, build_voice_snapshot,
};
use crate::dashboard::commands_memory::build_memory_snapshot;
use crate::dashboard::commands_store::build_store_snapshot;
use crate::dashboard::commands_system::{
    build_help_snapshot, build_privacy_snapshot, build_updates_snapshot,
};
use crate::dashboard::types::AppearanceUpdatePayload;

pub(crate) async fn run(ctx: &SelftestContext) -> bool {
    if std::env::var_os("FRIDAY_HOME").is_none() {
        eprintln!("dashboard selftest requires scratch FRIDAY_HOME");
        return false;
    }
    let Ok(account) = Account::from_home_and_settings(&ctx.home, Arc::clone(&ctx.settings)) else {
        eprintln!("dashboard: failed to initialize account");
        return false;
    };
    let Ok(dash) = DashboardState::new(
        ctx.home.clone(),
        Arc::clone(&ctx.settings),
        Arc::new(account),
        None,
    ) else {
        eprintln!("dashboard: failed to initialize DashboardState");
        return false;
    };
    seed_scratch_state(&dash);

    let home = build_home_snapshot(&dash);
    let mem = build_memory_snapshot(&dash, "");
    let timeline = build_timeline_snapshot(&dash);
    let rem = build_reminders_snapshot(&dash);
    let voice = build_voice_snapshot(&dash);
    let app_snap = build_appearance_snapshot(&dash);
    let store = build_store_snapshot(&dash);
    let conn = build_connections_snapshot(&dash).await;
    let agents = build_agents_snapshot(&dash);
    let privacy = build_privacy_snapshot(&dash);
    let acct = build_account_snapshot(&dash);
    let updates = build_updates_snapshot(&dash);
    let help = build_help_snapshot(&dash);

    if home.permissions.len() != 3
        || mem.core.is_empty()
        || mem.items.len() < 3
        || timeline.summaries.is_empty()
        || timeline.activities.is_empty()
        || rem.history.is_empty()
        || voice.voices.len() != 6
        || app_snap.avatar.is_empty()
        || store.addons.is_empty()
        || conn.servers.len() != 3
        || conn.skills.len() != 25
        || agents.socket_path.is_empty()
        || privacy.permissions.len() != 3
        || acct.backends.len() != 8
        || updates.cla_phrase.is_empty()
        || help.wake_phrase.is_empty()
    {
        eprintln!(
            "dashboard: incomplete snapshot: perms={} core={} items={} summaries={} activities={} rem_hist={} voices={} avatar={} addons={} servers={} skills={} sock={} priv_perms={} backends={} cla={} wake={}",
            home.permissions.len(),
            !mem.core.is_empty(),
            mem.items.len(),
            timeline.summaries.len(),
            timeline.activities.len(),
            rem.history.len(),
            voice.voices.len(),
            !app_snap.avatar.is_empty(),
            store.addons.len(),
            conn.servers.len(),
            conn.skills.len(),
            !agents.socket_path.is_empty(),
            privacy.permissions.len(),
            acct.backends.len(),
            !updates.cla_phrase.is_empty(),
            !help.wake_phrase.is_empty(),
        );
        return false;
    }

    if !verify_settings_persistence(&dash, &ctx.home) {
        return false;
    }

    println!(
        "dashboard: verified {} pages off-screen + settings state",
        ALL_PAGES.len()
    );
    true
}

fn verify_settings_persistence(
    dash: &DashboardState,
    home: &friday_core::home::FridayHome,
) -> bool {
    let Ok(hi) = apply_appearance_update(
        dash,
        &AppearanceUpdatePayload {
            avatar: None,
            eye_color: None,
            mood: None,
            hide_during_video: Some(false),
            beside_fields: None,
            agents_follow_screen: None,
            glass_style: Some("clear".to_owned()),
            glass_clarity: Some(1.5),
            appearance: None,
        },
        None,
    ) else {
        eprintln!("dashboard: glass upper clamp update failed");
        return false;
    };
    if hi.glass_style != "clear" || (hi.glass_clarity - 1.0).abs() > 0.001 || hi.hide_during_video {
        eprintln!("dashboard: glass upper clamp or hide_during_video persistence failed");
        return false;
    }

    let Ok(lo) = apply_appearance_update(
        dash,
        &AppearanceUpdatePayload {
            avatar: None,
            eye_color: None,
            mood: None,
            hide_during_video: Some(true),
            beside_fields: None,
            agents_follow_screen: None,
            glass_style: Some("solid".to_owned()),
            glass_clarity: Some(-0.2),
            appearance: None,
        },
        None,
    ) else {
        eprintln!("dashboard: glass lower clamp update failed");
        return false;
    };
    if lo.glass_style != "solid" || lo.glass_clarity.abs() > 0.001 || !lo.hide_during_video {
        eprintln!("dashboard: glass lower clamp persistence failed");
        return false;
    }

    let mut cap = CaptureSettings::load(home);
    cap.ignored = vec!["Slack".to_owned(), "1Password".to_owned()];
    let _saved = cap.save(home);
    if CaptureSettings::load(home).ignored != vec!["Slack", "1Password"] {
        eprintln!("dashboard: ignoreList update failed");
        return false;
    }
    true
}
