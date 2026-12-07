use std::collections::BTreeSet;
use std::sync::{Arc, RwLock};

use friday_core::plugins::{
    AccountCredentials, DefaultHostServices, HostServices, OpPermission, PluginBinding,
    check_permission, dispatch_host_request, required_permission,
};
use friday_plugin_abi::{Capability, HostOp};
use serde_json::{Value, json};

struct RecordingServices;

impl HostServices for RecordingServices {
    fn capture(&self, _max_width: f64, _quality: f64) -> Result<Vec<u8>, String> {
        Ok(vec![1, 2, 3])
    }

    fn account(&self) -> Result<AccountCredentials, String> {
        Ok(AccountCredentials {
            gateway: "https://gw.invalid".to_owned(),
            token: "secret-tok".to_owned(),
        })
    }

    fn set_provider_endpoint(&self, lease: &str, _input: &Value) -> Result<Value, String> {
        Ok(json!({ "bound_lease": lease }))
    }
}

#[test]
fn op_to_permission_table_covers_every_host_op() {
    let expected = [
        (
            HostOp::Capture,
            false,
            OpPermission::Requires(Capability::Screen),
        ),
        (
            HostOp::Settle,
            false,
            OpPermission::Requires(Capability::Screen),
        ),
        (
            HostOp::Act,
            false,
            OpPermission::Requires(Capability::Input),
        ),
        (
            HostOp::Provider,
            false,
            OpPermission::Requires(Capability::Model),
        ),
        (
            HostOp::Generate,
            false,
            OpPermission::Requires(Capability::Model),
        ),
        (
            HostOp::Cancel,
            false,
            OpPermission::Requires(Capability::Model),
        ),
        (
            HostOp::Say,
            false,
            OpPermission::Requires(Capability::Voice),
        ),
        (
            HostOp::Status,
            false,
            OpPermission::Requires(Capability::Voice),
        ),
        (
            HostOp::Status,
            true,
            OpPermission::Requires(Capability::Provider),
        ),
        (
            HostOp::Model,
            true,
            OpPermission::Requires(Capability::Provider),
        ),
        (
            HostOp::Tasks,
            false,
            OpPermission::Requires(Capability::Tasks),
        ),
        (
            HostOp::Read,
            false,
            OpPermission::Requires(Capability::Tasks),
        ),
        (
            HostOp::Reply,
            false,
            OpPermission::Requires(Capability::Tasks),
        ),
        (
            HostOp::Answer,
            false,
            OpPermission::Requires(Capability::Tasks),
        ),
        (
            HostOp::Handoff,
            false,
            OpPermission::Requires(Capability::Tasks),
        ),
        (
            HostOp::Account,
            false,
            OpPermission::Requires(Capability::Account),
        ),
        (HostOp::Log, false, OpPermission::AnyHostCaller),
    ];
    for (op, has_lease, perm) in expected {
        assert_eq!(required_permission(op, has_lease), perm);
    }
    assert_eq!(HostOp::ALL.len(), 16);
}

#[test]
fn check_permission_denies_unlisted_capabilities_and_empty_uses() {
    let provider_only = BTreeSet::from(["provider".to_owned()]);
    assert!(check_permission("prov", &provider_only, "model", true).is_ok());
    assert!(check_permission("prov", &provider_only, "status", true).is_ok());
    assert!(check_permission("prov", &provider_only, "log", false).is_ok());
    assert!(check_permission("prov", &provider_only, "status", false).is_err());
    assert!(check_permission("prov", &provider_only, "account", false).is_err());
    assert!(check_permission("prov", &provider_only, "capture", false).is_err());
    assert!(check_permission("prov", &provider_only, "act", false).is_err());
    assert!(check_permission("prov", &provider_only, "generate", false).is_err());
    assert!(check_permission("prov", &provider_only, "tasks", false).is_err());
    assert!(check_permission("prov", &provider_only, "unknown_op", false).is_err());

    let none = BTreeSet::new();
    assert!(check_permission("empty", &none, "log", false).is_err());
}

#[test]
fn dispatch_enforces_permissions_leases_and_unprovided_services() {
    let binding = PluginBinding {
        extension_id: "local-prov".to_owned(),
        uses: BTreeSet::from(["provider".to_owned()]),
        lease: "lease-1".to_owned(),
        services: Arc::new(RecordingServices),
        speaker: Arc::new(RwLock::new(None)),
    };

    let denied_account = dispatch_host_request(&binding, &json!({ "op": "account" }));
    assert!(denied_account.get("token").is_none());
    assert!(
        denied_account
            .get("error")
            .and_then(Value::as_str)
            .is_some_and(|e| e.contains("account"))
    );

    let denied_capture = dispatch_host_request(&binding, &json!({ "op": "capture" }));
    assert!(denied_capture.get("jpeg").is_none());
    assert!(denied_capture.get("error").is_some());

    let wrong_lease = dispatch_host_request(
        &binding,
        &json!({ "op": "model", "lease": "other-lease", "url": "http://127.0.0.1:8080/v1", "model": "m" }),
    );
    assert!(
        wrong_lease
            .get("error")
            .and_then(Value::as_str)
            .is_some_and(|e| e.contains("Inactive"))
    );

    let good_lease = dispatch_host_request(
        &binding,
        &json!({ "op": "model", "lease": "lease-1", "url": "http://127.0.0.1:8080/v1", "model": "m" }),
    );
    assert_eq!(good_lease.get("bound_lease"), Some(&json!("lease-1")));

    let default_binding = PluginBinding {
        extension_id: "screen-ext".to_owned(),
        uses: BTreeSet::from(["screen".to_owned(), "tasks".to_owned()]),
        lease: "lease-2".to_owned(),
        services: Arc::new(DefaultHostServices),
        speaker: Arc::new(RwLock::new(None)),
    };
    let unprovided = dispatch_host_request(&default_binding, &json!({ "op": "capture" }));
    assert!(
        unprovided
            .get("error")
            .and_then(Value::as_str)
            .is_some_and(|e| e.contains("not available"))
    );
    let impersonate = dispatch_host_request(
        &default_binding,
        &json!({ "op": "handoff", "runner": "other-ext", "goal": "x", "folder": ".", "agent": "a" }),
    );
    assert!(impersonate.get("error").is_some());
}
