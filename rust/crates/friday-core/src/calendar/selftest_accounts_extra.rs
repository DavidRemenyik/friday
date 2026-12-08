use std::sync::PoisonError;

use serde_json::{Value, json};

use crate::account::SecretString;
use crate::home::FridayHome;
use crate::secrets::Secrets;

use super::GoogleCalendar;
use super::selftest::check;
use super::selftest_mock::CalendarMockServer;
use super::types::{
    CLIENT_ID_KEY, CLIENT_SECRET_KEY, CalendarRow, DOMAINS_KEY, scoped, set_client_cli,
};

pub(super) async fn verify_disconnect_oauth_and_cli(
    ok: &mut bool,
    cal: &GoogleCalendar,
    server: &CalendarMockServer,
    secrets: &Secrets,
    home: &FridayHome,
    pp: &str,
    mm: &str,
) {
    cal.disconnect(mm).await;
    let revoked_ok = server
        .state
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .revoked
        == vec!["r-mm".to_owned()];
    check(
        ok,
        "calendar-accounts",
        cal.accounts() == vec![pp.to_owned()] && revoked_ok,
        "example.org disconnected and revoked, example.com kept",
    );
    let rows = cal.rows();
    check(
        ok,
        "calendar-accounts",
        rows == vec![
            CalendarRow {
                email: Some(pp.to_owned()),
                domain: Some("example.com".to_owned()),
                connected: true,
            },
            CalendarRow {
                email: None,
                domain: Some("example.org".to_owned()),
                connected: false,
            },
        ],
        "rows",
    );

    let connected_oauth = cal.connect(None, Some("example.org")).await;
    check(
        ok,
        "calendar-accounts",
        connected_oauth.get("done").and_then(Value::as_str)
            == Some("Google Calendar oauth@example.org is connected.")
            && cal.accounts().contains(&"oauth@example.org".to_owned()),
        "browser PKCE sign-in connects example.org",
    );

    let tmp_file = home.join("friday-google-client.json");
    let _w = tokio::fs::write(
        &tmp_file,
        json!({ "installed": { "client_id": "id-example", "client_secret": "secret-example" } })
            .to_string(),
    )
    .await;
    let status = set_client_cli(
        secrets,
        &[
            tmp_file.to_string_lossy().into_owned(),
            "Example.org".to_owned(),
        ],
    );
    secrets.reload();
    check(
        ok,
        "calendar-accounts",
        status == 0
            && secrets
                .read(&scoped(CLIENT_ID_KEY, "example.org"))
                .as_ref()
                .map(SecretString::expose)
                == Some("id-example")
            && secrets
                .read(DOMAINS_KEY)
                .as_ref()
                .is_some_and(|s| s.expose().split(',').any(|d| d == "example.org")),
        "set-google-client saves the client for example.org",
    );
    let _rm = tokio::fs::remove_file(&tmp_file).await;
    check(
        ok,
        "calendar-accounts",
        set_client_cli(secrets, &["missing.json".to_owned()]) == 2,
        "missing domain refused",
    );
    secrets.write(&scoped(CLIENT_ID_KEY, "example.org"), "");
    secrets.write(&scoped(CLIENT_SECRET_KEY, "example.org"), "");
    secrets.write(DOMAINS_KEY, "");
}
