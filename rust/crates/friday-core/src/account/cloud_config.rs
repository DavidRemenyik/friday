use std::collections::BTreeSet;

use friday_cloud::SealedService;
use url::Url;

use crate::services::{
    DEFAULT_CONTEXT_URL, DEFAULT_GATEWAY_URL, context_url, gateway_url, valid_service_url,
};
use crate::settings::Settings;

struct ServiceSpec {
    name: &'static str,
    default_raw: &'static str,
    override_url: Option<Url>,
}

// Mirrors `Config.sealedServices` in `Sources/Friday/Support.swift` L83-94.
pub(crate) fn build_services_from_settings(
    settings: &Settings,
    test_overrides: bool,
) -> (Vec<SealedService>, Option<Url>) {
    let mut services = Vec::new();
    let specs = [
        ServiceSpec {
            name: "gateway",
            default_raw: option_env!("FRIDAY_GATEWAY_URL").unwrap_or(DEFAULT_GATEWAY_URL),
            override_url: gateway_url(settings),
        },
        ServiceSpec {
            name: "context",
            default_raw: option_env!("FRIDAY_CONTEXT_URL").unwrap_or(DEFAULT_CONTEXT_URL),
            override_url: context_url(settings),
        },
    ];
    for spec in specs {
        push_service_pair(&mut services, spec, settings, test_overrides);
    }

    let jwks = if test_overrides {
        settings
            .raw_string("attestationJWKS")
            .and_then(|raw| Url::parse(raw.trim()).ok())
    } else {
        None
    };
    (services, jwks)
}

pub(crate) fn normalized_host(url: &Url) -> Option<String> {
    let host = url.host_str()?;
    let stripped = host
        .strip_prefix('[')
        .and_then(|rest| rest.strip_suffix(']'))
        .unwrap_or(host);
    Some(stripped.to_ascii_lowercase())
}

fn push_service_pair(
    out: &mut Vec<SealedService>,
    spec: ServiceSpec,
    settings: &Settings,
    test_overrides: bool,
) {
    let digests = if test_overrides {
        parse_override_digests(settings, spec.name)
            .unwrap_or_else(|| SealedService::released(spec.name))
    } else {
        SealedService::released(spec.name)
    };
    if let Some(default_url) = valid_service_url(spec.default_raw) {
        out.push(SealedService::new(default_url, digests.clone()));
    }
    if test_overrides && let Some(extra) = spec.override_url {
        let duplicate = out.iter().any(|existing| {
            existing.base().scheme() == extra.scheme()
                && normalized_host(existing.base()) == normalized_host(&extra)
                && existing.base().port_or_known_default() == extra.port_or_known_default()
        });
        if !duplicate {
            out.push(SealedService::new(extra, digests));
        }
    }
}

fn parse_override_digests(settings: &Settings, name: &str) -> Option<BTreeSet<String>> {
    let raw = settings.raw_string(&format!("{name}Digests"))?;
    let set: BTreeSet<String> = raw
        .split([',', '\n', ' '])
        .map(str::trim)
        .filter(|item| !item.is_empty())
        .map(str::to_owned)
        .collect();
    (!set.is_empty()).then_some(set)
}
