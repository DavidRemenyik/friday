use url::Url;

use crate::settings::Settings;

pub const DEFAULT_GATEWAY_URL: &str = "https://gateway.friday.vastveit.dev";
pub const DEFAULT_CONTEXT_URL: &str = "https://context.friday.vastveit.dev";
pub const DEFAULT_TESTFLIGHT_URL: &str = "https://testflight.apple.com/join/wg38agYN";
pub const DEFAULT_UPDATE_URL: &str = "https://friday.vastveit.dev/download/latest.json";
pub const DEFAULT_REPO_URL: &str = "https://github.com/kristianvast/friday";
pub const DEFAULT_TEAM_ID: &str = "CVJWS3US42";
pub const DEFAULT_FIREBASE_API_KEY: &str = "AIzaSyBOFFWj9kmKo8rGsPKNRG9eu3t_eOhTa54";

pub fn gateway_url(settings: &Settings) -> Option<Url> {
    resolve_service_url(
        settings,
        "gatewayURL",
        option_env!("FRIDAY_GATEWAY_URL"),
        DEFAULT_GATEWAY_URL,
    )
}

pub fn context_url(settings: &Settings) -> Option<Url> {
    resolve_service_url(
        settings,
        "contextURL",
        option_env!("FRIDAY_CONTEXT_URL"),
        DEFAULT_CONTEXT_URL,
    )
}

pub fn test_flight_url(settings: &Settings) -> Option<Url> {
    resolve_service_url(
        settings,
        "testFlightURL",
        option_env!("FRIDAY_TESTFLIGHT_URL"),
        DEFAULT_TESTFLIGHT_URL,
    )
}

pub fn update_url(settings: &Settings) -> Option<Url> {
    resolve_service_url(
        settings,
        "updateURL",
        option_env!("FRIDAY_UPDATE_URL"),
        DEFAULT_UPDATE_URL,
    )
}

pub fn repo_url() -> &'static str {
    non_empty_opt(option_env!("FRIDAY_REPO_URL")).unwrap_or(DEFAULT_REPO_URL)
}

pub fn expected_team_id() -> &'static str {
    non_empty_opt(option_env!("FRIDAY_TEAM_ID")).unwrap_or(DEFAULT_TEAM_ID)
}

pub fn firebase_api_key(settings: &Settings) -> String {
    settings
        .raw_string("firebaseAPIKey")
        .filter(|s| !s.is_empty())
        .or_else(|| non_empty_opt(option_env!("FRIDAY_FIREBASE_API_KEY")).map(str::to_owned))
        .unwrap_or_else(|| DEFAULT_FIREBASE_API_KEY.to_owned())
}

pub fn resolve_service_url(
    settings: &Settings,
    setting_key: &str,
    build_time: Option<&str>,
    fallback: &str,
) -> Option<Url> {
    let candidate = settings
        .raw_string(setting_key)
        .filter(|s| !s.is_empty())
        .or_else(|| non_empty_opt(build_time).map(str::to_owned))
        .unwrap_or_else(|| fallback.to_owned());
    valid_service_url(&candidate)
}

pub fn valid_service_url(value: &str) -> Option<Url> {
    let trimmed = value.trim();
    if trimmed.is_empty() {
        return None;
    }
    let parsed = Url::parse(trimmed).ok()?;
    if parsed.cannot_be_a_base() {
        return None;
    }
    let host = parsed.host_str().filter(|h| !h.is_empty())?;
    if !parsed.username().is_empty() || parsed.password().is_some() || has_userinfo_at(trimmed) {
        return None;
    }
    if parsed.query().is_some() || parsed.fragment().is_some() {
        return None;
    }
    let allowed = match parsed.scheme() {
        "https" => true,
        "http" => matches!(host, "localhost" | "127.0.0.1" | "[::1]"),
        _ => false,
    };
    allowed.then_some(parsed)
}

fn has_userinfo_at(trimmed: &str) -> bool {
    let Some((_, rest)) = trimmed.split_once("://") else {
        return false;
    };
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    authority.contains('@')
}

fn non_empty_opt(value: Option<&str>) -> Option<&str> {
    value.filter(|s| !s.is_empty())
}
