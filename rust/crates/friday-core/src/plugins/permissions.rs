use std::collections::BTreeSet;

use friday_plugin_abi::{Capability, HostOp};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpPermission {
    Requires(Capability),
    AnyHostCaller,
}

pub const fn required_permission(op: HostOp, has_lease: bool) -> OpPermission {
    match op {
        HostOp::Capture | HostOp::Settle => OpPermission::Requires(Capability::Screen),
        HostOp::Act => OpPermission::Requires(Capability::Input),
        HostOp::Provider | HostOp::Generate | HostOp::Cancel => {
            OpPermission::Requires(Capability::Model)
        }
        HostOp::Say => OpPermission::Requires(Capability::Voice),
        HostOp::Status => {
            if has_lease {
                OpPermission::Requires(Capability::Provider)
            } else {
                OpPermission::Requires(Capability::Voice)
            }
        }
        HostOp::Model => OpPermission::Requires(Capability::Provider),
        HostOp::Tasks | HostOp::Read | HostOp::Reply | HostOp::Answer | HostOp::Handoff => {
            OpPermission::Requires(Capability::Tasks)
        }
        HostOp::Account => OpPermission::Requires(Capability::Account),
        HostOp::Log => OpPermission::AnyHostCaller,
    }
}

pub fn check_permission(
    extension_id: &str,
    granted_uses: &BTreeSet<String>,
    op_name: &str,
    has_lease: bool,
) -> Result<HostOp, String> {
    let Some(op) = HostOp::parse(op_name) else {
        return Err(format!("Friday has no op called {op_name}."));
    };
    match required_permission(op, has_lease) {
        OpPermission::AnyHostCaller => {
            if granted_uses.is_empty() {
                Err(format!(
                    "Extension '{extension_id}' has no host permissions for op '{op_name}'."
                ))
            } else {
                Ok(op)
            }
        }
        OpPermission::Requires(cap) => {
            if granted_uses.contains(cap.as_str()) {
                Ok(op)
            } else {
                Err(format!(
                    "Extension '{extension_id}' lacks permission '{}' for host op '{op_name}'.",
                    cap.as_str()
                ))
            }
        }
    }
}
