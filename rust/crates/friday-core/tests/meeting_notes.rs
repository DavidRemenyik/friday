use std::error::Error;
use std::sync::Arc;
use std::time::Duration;

use friday_core::FridayHome;
use friday_core::chronicle::{StructuredFuture, StructuredModel};
use friday_core::meeting::mic_users::parse_pactl_source_outputs;
use friday_core::meeting::{
    CallMonitor, MicUser, MonitorAction, PollContext, RecordingMode, SpeakerDiarizer,
    TimedSpeakerSegment, TrackSource, TranscriptLine, WriteNotesParams, is_call, label_speakers,
    without_echo, write_notes,
};
use friday_core::memory::Memory;
use friday_core::proactive::IdleMonitor;
use friday_platform::{ActivitySource, ForegroundSnapshot, PlatformError, SessionActivity};
use serde_json::{Value, json};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn Error>>;

fn temp_home() -> Result<(TempDir, FridayHome), Box<dyn Error>> {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    Ok((dir, home))
}

struct StaticSession(SessionActivity);

impl ActivitySource for StaticSession {
    fn session(&self) -> SessionActivity {
        self.0
    }

    fn foreground(&self) -> Result<Option<ForegroundSnapshot>, PlatformError> {
        Ok(None)
    }
}

struct StubModel(Value);

impl StructuredModel for StubModel {
    fn structured<'a>(
        &'a self,
        _model: &'a str,
        _instruction: &'a str,
        _prompt: &'a str,
        _timeout: Duration,
    ) -> StructuredFuture<'a> {
        let v = self.0.clone();
        Box::pin(async move { Ok(v) })
    }
}

struct FixedDiarizer(Vec<TimedSpeakerSegment>);

impl SpeakerDiarizer for FixedDiarizer {
    fn diarize(&self, _others_audio: &std::path::Path) -> Result<Vec<TimedSpeakerSegment>, String> {
        Ok(self.0.clone())
    }
}

#[test]
fn idle_monitor_call_monitor_echo_filter_and_pactl_parser() {
    let src = Arc::new(StaticSession(SessionActivity {
        unlocked: true,
        idle_seconds: Some(150.0),
        display_kept_awake: false,
    }));
    let mut idle = IdleMonitor::new(src);
    assert!(!idle.is_screen_locked());
    assert!(idle.is_user_away(120.0));
    assert!(!idle.is_user_away(200.0));
    idle.set_locked_for_test(true);
    assert!(idle.is_user_away(999.0));

    assert!(is_call("us.zoom.xos") && is_call("discord") && !is_call("notepad"));
    let mut monitor = CallMonitor::default();
    let zoom = [MicUser {
        pid: 88,
        app_id: "zoom".to_owned(),
    }];
    let ctx = |now: f64, mode: RecordingMode| PollContext {
        now,
        self_pid: 1,
        mode,
        enabled: true,
        onboarding_needed: false,
    };
    assert_eq!(
        monitor.poll(ctx(10.0, RecordingMode::Idle), &zoom),
        MonitorAction::OfferNotes
    );
    assert_eq!(
        monitor.poll(ctx(15.0, RecordingMode::Automatic), &[]),
        MonitorAction::None
    );
    assert_eq!(
        monitor.poll(ctx(21.0, RecordingMode::Automatic), &[]),
        MonitorAction::DismissAndStop {
            stop_automatic: true
        }
    );

    let pactl = "\
Source Output #42
\tProperties:
\t\tapplication.name = \"Chromium\"
\t\tapplication.process.id = \"9123\"
\t\tapplication.process.binary = \"chrome\"
";
    assert_eq!(
        parse_pactl_source_outputs(pactl),
        vec![MicUser {
            pid: 9123,
            app_id: "chrome".to_owned()
        }]
    );

    let raw_lines = vec![
        TranscriptLine {
            start: 1.0,
            end: 3.0,
            source: TrackSource::Others,
            text: "Let us ship the release on Tuesday.".to_owned(),
            speaker: String::new(),
        },
        TranscriptLine {
            start: 1.4,
            end: 3.1,
            source: TrackSource::Me,
            text: "Let us ship the release on Tuesday".to_owned(),
            speaker: String::new(),
        },
        TranscriptLine {
            start: 4.0,
            end: 5.5,
            source: TrackSource::Me,
            text: "Sounds good, I will prepare the notes.".to_owned(),
            speaker: String::new(),
        },
    ];
    let mut cleaned = without_echo(&raw_lines);
    assert_eq!(cleaned.len(), 2);
    label_speakers(
        &mut cleaned,
        &[TimedSpeakerSegment {
            start: 0.5,
            end: 3.5,
            speaker_id: "spk_a".to_owned(),
        }],
    );
    assert_eq!(
        cleaned.first().map(|l| l.speaker.as_str()),
        Some("Speaker 1")
    );
    assert_eq!(cleaned.get(1).map(|l| l.speaker.as_str()), Some("Me"));
}

#[tokio::test]
async fn meeting_write_notes_saves_transcript_and_memory_note() -> TestResult {
    let (_dir, home) = temp_home()?;
    let memory = Memory::new(home.path());
    let folder = home.join("meetings/test-call");
    std::fs::create_dir_all(&folder)?;
    let lines = vec![
        TranscriptLine {
            start: 0.0,
            end: 4.0,
            source: TrackSource::Others,
            text: "Hi, this is Anna. Let us ship in March.".to_owned(),
            speaker: String::new(),
        },
        TranscriptLine {
            start: 5.0,
            end: 8.0,
            source: TrackSource::Me,
            text: "Agreed, I will update the roadmap.".to_owned(),
            speaker: String::new(),
        },
    ];
    let model = StubModel(json!({
        "title": "March Launch",
        "summary": "Anna and I agreed to launch in March.",
        "decisions": ["Launch in March"],
        "action_items": [{ "owner": "Me", "task": "Update roadmap", "due": "tomorrow" }],
        "speakers": { "Speaker 1": "Anna" }
    }));
    let diarizer = FixedDiarizer(vec![TimedSpeakerSegment {
        start: 0.0,
        end: 4.5,
        speaker_id: "a".to_owned(),
    }]);
    let msg = write_notes(WriteNotesParams {
        folder: &folder,
        started_at: 1_800_000_000.0,
        lines: &lines,
        calendar_events_json: None,
        diarizer: &diarizer,
        model: &model,
        memory: &memory,
    })
    .await;
    assert_eq!(msg, "Saved meeting notes: March Launch.");
    let md = std::fs::read_to_string(folder.join("transcript.md"))?;
    assert!(md.contains("[00:00] Anna:") && md.contains("[00:05] Me:"));
    assert!(memory.all_notes().iter().any(|n| n.kind == "meeting"));
    Ok(())
}
