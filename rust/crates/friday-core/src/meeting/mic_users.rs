#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MicUser {
    pub pid: u32,
    pub app_id: String,
}

pub trait MicrophoneWatcher: Send + Sync {
    fn microphone_users(&self) -> Vec<MicUser>;
}

#[derive(Debug, Default)]
pub struct NoopMicrophoneWatcher;

impl MicrophoneWatcher for NoopMicrophoneWatcher {
    fn microphone_users(&self) -> Vec<MicUser> {
        Vec::new()
    }
}

#[derive(Debug, Default)]
pub struct PipewireMicrophoneWatcher;

impl MicrophoneWatcher for PipewireMicrophoneWatcher {
    fn microphone_users(&self) -> Vec<MicUser> {
        #[cfg(target_os = "linux")]
        {
            let Ok(out) = std::process::Command::new("pactl")
                .args(["list", "source-outputs"])
                .output()
            else {
                return Vec::new();
            };
            if !out.status.success() {
                return Vec::new();
            }
            parse_pactl_source_outputs(&String::from_utf8_lossy(&out.stdout))
        }
        #[cfg(not(target_os = "linux"))]
        {
            Vec::new()
        }
    }
}

pub fn parse_pactl_source_outputs(text: &str) -> Vec<MicUser> {
    let mut users = Vec::new();
    let mut current_pid: Option<u32> = None;
    let mut current_binary: Option<String> = None;
    let mut current_name: Option<String> = None;

    let flush = |users: &mut Vec<MicUser>,
                 pid: &mut Option<u32>,
                 binary: &mut Option<String>,
                 name: &mut Option<String>| {
        let app = binary
            .take()
            .filter(|s| !s.is_empty())
            .or_else(|| name.take().filter(|s| !s.is_empty()));
        if let (Some(p), Some(app_id)) = (pid.take(), app) {
            users.push(MicUser { pid: p, app_id });
        }
    };

    for raw_line in text.lines() {
        let line = raw_line.trim();
        if line.starts_with("Source Output #") {
            flush(
                &mut users,
                &mut current_pid,
                &mut current_binary,
                &mut current_name,
            );
            continue;
        }
        if let Some((key, val)) = line.split_once('=') {
            let key = key.trim();
            let val = val.trim().trim_matches('"');
            match key {
                "application.process.id" => current_pid = val.parse::<u32>().ok(),
                "application.process.binary" => current_binary = Some(val.to_owned()),
                "application.name" => current_name = Some(val.to_owned()),
                _ => {}
            }
        }
    }
    flush(
        &mut users,
        &mut current_pid,
        &mut current_binary,
        &mut current_name,
    );
    users
}
