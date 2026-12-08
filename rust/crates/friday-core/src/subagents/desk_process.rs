use std::collections::BTreeMap;
use std::process::Stdio;
use std::time::Duration;

use tokio::process::Command;

use crate::log::Log;

use super::types::{CommandOutput, CommandRunner, SubagentFuture};

#[derive(Debug, Default)]
pub struct ProcessCommandRunner;

impl CommandRunner for ProcessCommandRunner {
    fn run<'a>(
        &'a self,
        program: &'a str,
        args: &'a [String],
        env: &'a BTreeMap<String, String>,
        timeout: Duration,
    ) -> SubagentFuture<'a, CommandOutput> {
        let program = program.to_owned();
        let args = args.to_vec();
        let env = env.clone();
        Box::pin(async move {
            let mut cmd = Command::new(&program);
            cmd.args(&args)
                .envs(&env)
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped());
            match tokio::time::timeout(timeout, cmd.output()).await {
                Ok(Ok(out)) => CommandOutput {
                    succeeded: out.status.success(),
                    status: out.status.code().unwrap_or(-1),
                    stdout: String::from_utf8_lossy(&out.stdout).into_owned(),
                    stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
                },
                Ok(Err(err)) => CommandOutput {
                    succeeded: false,
                    status: -1,
                    stdout: String::new(),
                    stderr: err.to_string(),
                },
                Err(_) => CommandOutput {
                    succeeded: false,
                    status: -1,
                    stdout: String::new(),
                    stderr: format!("Command timed out after {} s.", timeout.as_secs()),
                },
            }
        })
    }

    fn spawn_detached(
        &self,
        program: &str,
        args: &[String],
        env: &BTreeMap<String, String>,
    ) -> bool {
        let mut cmd = std::process::Command::new(program);
        cmd.args(args)
            .envs(env)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        match cmd.spawn() {
            Ok(_) => true,
            Err(err) => {
                Log::write(&format!(
                    "subagents: starting Friday Agents Chat failed: {err}"
                ));
                false
            }
        }
    }
}
