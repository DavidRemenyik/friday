#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(i32)]
pub enum ExitCode {
    Success = 0,
    GeneralError = 1,
    InvalidArgs = 2,
    ChecksumMismatch = 3,
    RunningInstanceFailed = 4,
    WebView2Failed = 5,
    FilesystemError = 6,
    RegistrationError = 7,
    Cancelled = 8,
}

impl ExitCode {
    pub const fn code(self) -> i32 {
        self as i32
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Install,
    Uninstall,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum QaState {
    Waking,
    Idle,
    Installing(f32),
    Finished,
    Failed,
}

#[derive(Debug, Clone, PartialEq)]
pub struct CliOptions {
    pub mode: Mode,
    pub silent: bool,
    pub purge_data: bool,
    pub launch_after_install: Option<bool>,
    pub qa_force_webview2_missing: bool,
    pub qa_state: Option<QaState>,
}

impl Default for CliOptions {
    fn default() -> Self {
        Self {
            mode: Mode::Install,
            silent: false,
            purge_data: false,
            launch_after_install: None,
            qa_force_webview2_missing: false,
            qa_state: None,
        }
    }
}

impl CliOptions {
    pub const fn should_launch_after_install(&self) -> bool {
        match self.launch_after_install {
            Some(flag) => flag,
            None => !self.silent,
        }
    }

    pub fn parse<I, S>(args: I) -> Result<Self, String>
    where
        I: IntoIterator<Item = S>,
        S: AsRef<str>,
    {
        let mut opts = Self::default();
        let mut iter = args.into_iter();
        while let Some(raw) = iter.next() {
            let arg = raw.as_ref();
            match arg.to_ascii_lowercase().as_str() {
                "/s" | "--silent" | "-s" => opts.silent = true,
                "/uninstall" | "--uninstall" => opts.mode = Mode::Uninstall,
                "/purge-data" | "--purge-data" => opts.purge_data = true,
                "/launch" | "--launch" => opts.launch_after_install = Some(true),
                "/no-launch" | "--no-launch" => opts.launch_after_install = Some(false),
                "--qa-force-webview2-missing" => opts.qa_force_webview2_missing = true,
                "--qa-state" => {
                    let value = iter
                        .next()
                        .ok_or_else(|| String::from("missing value after --qa-state"))?;
                    opts.qa_state = Some(parse_qa_state(value.as_ref())?);
                }
                _ => return Err(format!("unknown option: {arg}")),
            }
        }
        Ok(opts)
    }
}

fn parse_qa_state(raw: &str) -> Result<QaState, String> {
    let lower = raw.to_ascii_lowercase();
    if let Some(pct_str) = lower.strip_prefix("installing:") {
        let pct: u8 = pct_str
            .parse()
            .map_err(|_| format!("invalid installing percent: {pct_str}"))?;
        let clamped = pct.min(100);
        return Ok(QaState::Installing(f32::from(clamped) / 100.0));
    }
    match lower.as_str() {
        "waking" => Ok(QaState::Waking),
        "idle" => Ok(QaState::Idle),
        "finished" => Ok(QaState::Finished),
        "failed" => Ok(QaState::Failed),
        _ => Err(format!("unknown --qa-state value: {raw}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_defaults_to_interactive_install_with_launch() {
        let opts = CliOptions::parse(Vec::<&str>::new());
        assert_eq!(
            opts,
            Ok(CliOptions {
                mode: Mode::Install,
                silent: false,
                purge_data: false,
                launch_after_install: None,
                qa_force_webview2_missing: false,
                qa_state: None,
            })
        );
        if let Ok(parsed) = opts {
            assert!(parsed.should_launch_after_install());
        }
    }

    #[test]
    fn parse_silent_install_skips_launch_by_default() {
        let opts = CliOptions::parse(["/S"]);
        assert!(opts.is_ok());
        if let Ok(parsed) = opts {
            assert!(parsed.silent);
            assert_eq!(parsed.mode, Mode::Install);
            assert!(!parsed.should_launch_after_install());
        }
    }

    #[test]
    fn parse_uninstall_and_qa_flags() {
        let opts = CliOptions::parse([
            "/uninstall",
            "/S",
            "--purge-data",
            "--qa-force-webview2-missing",
            "--qa-state",
            "installing:75",
        ]);
        assert_eq!(
            opts,
            Ok(CliOptions {
                mode: Mode::Uninstall,
                silent: true,
                purge_data: true,
                launch_after_install: None,
                qa_force_webview2_missing: true,
                qa_state: Some(QaState::Installing(0.75)),
            })
        );
    }

    #[test]
    fn parse_rejects_unknown_switch() {
        assert!(CliOptions::parse(["--bogus"]).is_err());
    }
}
