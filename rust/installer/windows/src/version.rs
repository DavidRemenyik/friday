use std::cmp::Ordering;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Version {
    pub major: u64,
    pub minor: u64,
    pub patch: u64,
    pub build: u64,
}

impl Version {
    pub fn parse(raw: &str) -> Option<Self> {
        let trimmed = raw.trim().trim_start_matches('v');
        let core = trimmed.split(['-', '+']).next()?;
        let mut parts = core.split('.');
        let major = parts.next()?.parse::<u64>().ok()?;
        let minor = parts.next().map_or(Ok(0), str::parse::<u64>).ok()?;
        let patch = parts.next().map_or(Ok(0), str::parse::<u64>).ok()?;
        let build = parts.next().map_or(Ok(0), str::parse::<u64>).ok()?;
        if parts.next().is_some() {
            return None;
        }
        Some(Self {
            major,
            minor,
            patch,
            build,
        })
    }

    pub const fn is_nonzero(self) -> bool {
        self.major > 0 || self.minor > 0 || self.patch > 0 || self.build > 0
    }
}

impl Ord for Version {
    fn cmp(&self, other: &Self) -> Ordering {
        (self.major, self.minor, self.patch, self.build).cmp(&(
            other.major,
            other.minor,
            other.patch,
            other.build,
        ))
    }
}

impl PartialOrd for Version {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum InstallAction {
    Fresh,
    Upgrade,
    Reinstall,
    Downgrade,
}

pub fn classify_install(installed: Option<&str>, incoming: &str) -> InstallAction {
    let Some(existing_raw) = installed else {
        return InstallAction::Fresh;
    };
    let (Some(existing), Some(next)) = (Version::parse(existing_raw), Version::parse(incoming))
    else {
        return InstallAction::Reinstall;
    };
    match next.cmp(&existing) {
        Ordering::Greater => InstallAction::Upgrade,
        Ordering::Equal => InstallAction::Reinstall,
        Ordering::Less => InstallAction::Downgrade,
    }
}

pub fn is_valid_webview2_version(pv: &str) -> bool {
    Version::parse(pv).is_some_and(Version::is_nonzero)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_fresh_upgrade_reinstall_and_downgrade() {
        assert_eq!(classify_install(None, "0.1.0"), InstallAction::Fresh);
        assert_eq!(
            classify_install(Some("0.1.0"), "0.2.0"),
            InstallAction::Upgrade
        );
        assert_eq!(
            classify_install(Some("0.1.0"), "0.1.0"),
            InstallAction::Reinstall
        );
        assert_eq!(
            classify_install(Some("0.2.0"), "0.1.0"),
            InstallAction::Downgrade
        );
        assert_eq!(
            classify_install(Some("1.0.0"), "1.0.1"),
            InstallAction::Upgrade
        );
    }

    #[test]
    fn webview2_pv_requires_nonzero_version() {
        assert!(!is_valid_webview2_version(""));
        assert!(!is_valid_webview2_version("0.0.0.0"));
        assert!(!is_valid_webview2_version("not-a-version"));
        assert!(is_valid_webview2_version("131.0.2903.112"));
    }
}
