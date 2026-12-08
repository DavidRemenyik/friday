use std::collections::HashSet;
use std::fs;
use std::path::Path;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::home::FridayHome;
use crate::memory::Memory;

use super::recording::{MeetingRecording, TrackSource};
use super::selftest_stubs::{
    CaptureDreamPrompt, ScriptedTranscriber, StubDiarizer, StubMeetingModel, build_synthetic_call,
};
use super::{WriteNotesParams, is_call, write_notes};

pub async fn selftest(home: &FridayHome) -> bool {
    let mut passed = true;
    let mut check = |ok: bool, label: &str| {
        println!("{} {label}", if ok { "PASS" } else { "FAIL" });
        passed = passed && ok;
    };
    check(
        is_call("us.zoom.xos")
            && is_call("com.google.Chrome.helper")
            && is_call("com.microsoft.teams2")
            && is_call("zoom")
            && !is_call("com.apple.Music")
            && !is_call(""),
        "call apps",
    );
    let (me, others, segments, queue) = build_synthetic_call();
    let folder = home.join("meetings/selftest");
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64());
    let Ok(recording) = MeetingRecording::open(
        folder.clone(),
        false,
        now,
        Arc::new(ScriptedTranscriber(Mutex::new(queue))),
    ) else {
        check(false, "recording opens");
        return false;
    };
    for start in (0..me.len()).step_by(1_600) {
        let end = (start + 1_600).min(me.len());
        if let Some(m) = me.get(start..end) {
            recording.feed(TrackSource::Me, m);
        }
        if let Some(o) = others.get(start..end) {
            recording.feed(TrackSource::Others, o);
        }
    }
    let lines = recording.finish().await;
    check(
        lines
            .iter()
            .any(|l| l.source == TrackSource::Me && l.text.to_lowercase().contains("budget")),
        "my words transcribed",
    );
    check(
        lines
            .iter()
            .any(|l| l.source == TrackSource::Others && l.text.to_lowercase().contains("march")),
        "their words transcribed",
    );

    let memory = Memory::new(home.path());
    let msg = write_notes(WriteNotesParams {
        folder: &folder,
        started_at: now,
        lines: &lines,
        calendar_events_json: None,
        diarizer: &StubDiarizer(segments),
        model: &StubMeetingModel,
        memory: &memory,
    })
    .await;
    println!("  {msg}");
    verify_meeting_outputs(&folder, &memory, &mut check).await;
    passed
}

async fn verify_meeting_outputs(
    folder: &Path,
    memory: &Memory,
    check: &mut impl FnMut(bool, &str),
) {
    let document = fs::read_to_string(folder.join("transcript.md")).unwrap_or_default();
    let labels: HashSet<String> = document
        .lines()
        .filter_map(|row| {
            let (_, after) = row.strip_prefix('[')?.split_once(']')?;
            let (speaker, _) = after.split_once(':')?;
            Some(speaker.trim().to_owned())
        })
        .collect();
    let other_count = labels.iter().filter(|l| l.as_str() != "Me").count();
    check(
        labels.contains("Me") && other_count >= 2,
        &format!("speakers told apart: {labels:?}"),
    );
    let me_size = fs::metadata(folder.join("me.wav")).map_or(0, |m| m.len());
    let others_size = fs::metadata(folder.join("others.wav")).map_or(0, |m| m.len());
    check(
        me_size > 1_000 && others_size > 1_000,
        &format!("audio kept ({me_size} + {others_size} bytes)"),
    );
    let note = memory.all_notes().into_iter().find(|n| n.kind == "meeting");
    check(note.is_some(), "meeting note saved");
    check(
        memory
            .search("what did we agree with Anna", 5)
            .first()
            .is_some_and(|n| n.kind == "meeting"),
        "recall finds the meeting",
    );
    let seen = Arc::new(Mutex::new(String::new()));
    let _changed = memory
        .dream(&CaptureDreamPrompt(Arc::clone(&seen)), true)
        .await;
    let dreamed = seen.lock().unwrap_or_else(PoisonError::into_inner).clone();
    check(
        !dreamed.is_empty() && note.is_some_and(|n| !dreamed.contains(&n.id)),
        "dream leaves meeting notes alone",
    );
}
