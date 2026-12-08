use std::fmt::{self, Write as _};
use std::fs;
use std::path::Path;
use std::time::Duration;

use chrono::{DateTime, Local};
use friday_setup::{config, prompts};
use serde_json::Value;

use crate::chronicle::StructuredModel;
use crate::log::Log;
use crate::memory::Memory;

use super::recording::{TrackSource, TranscriptLine};
use super::{SpeakerDiarizer, label_speakers, without_echo};

const TRANSCRIPT_PROMPT_LIMIT: usize = 400_000;

pub fn format_transcript(lines: &[TranscriptLine]) -> String {
    lines
        .iter()
        .map(|line| {
            #[expect(
                clippy::cast_possible_truncation,
                clippy::cast_sign_loss,
                reason = "non-negative call timestamps convert to whole seconds"
            )]
            let secs = line.start.max(0.0).trunc() as u64;
            format!(
                "[{:02}:{:02}] {}: {}",
                secs / 60,
                secs % 60,
                line.speaker,
                line.text
            )
        })
        .collect::<Vec<_>>()
        .join("\n")
}

pub fn stamp(ts: f64, fmt: &str) -> String {
    #[expect(
        clippy::cast_possible_truncation,
        reason = "Unix epoch seconds fit in i64"
    )]
    DateTime::from_timestamp(ts.trunc() as i64, 0)
        .map(|dt| dt.with_timezone(&Local).format(fmt).to_string())
        .unwrap_or_default()
}

pub struct WriteNotesParams<'a> {
    pub folder: &'a Path,
    pub started_at: f64,
    pub lines: &'a [TranscriptLine],
    pub calendar_events_json: Option<&'a str>,
    pub diarizer: &'a dyn SpeakerDiarizer,
    pub model: &'a dyn StructuredModel,
    pub memory: &'a Memory,
}

impl fmt::Debug for WriteNotesParams<'_> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("WriteNotesParams")
            .field("folder", &self.folder)
            .field("started_at", &self.started_at)
            .field("line_count", &self.lines.len())
            .finish_non_exhaustive()
    }
}

pub async fn write_notes(params: WriteNotesParams<'_>) -> String {
    let mut lines = without_echo(params.lines);
    let max_end = lines.iter().map(|l| l.end).fold(0.0f64, f64::max);
    #[expect(
        clippy::cast_possible_truncation,
        clippy::cast_sign_loss,
        reason = "call duration in minutes fits in u64"
    )]
    let duration = ((max_end / 60.0) + 0.5).floor().max(1.0) as u64;
    let folder_name = params
        .folder
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("call");
    if lines.is_empty() {
        return format!(
            "That call had no speech I could make out. The audio is in meetings/{folder_name}."
        );
    }
    let segments = if lines.iter().any(|l| l.source == TrackSource::Others) {
        params
            .diarizer
            .diarize(&params.folder.join("others.wav"))
            .unwrap_or_else(|err| {
                Log::write(&format!("meeting: telling voices apart failed: {err}"));
                Vec::new()
            })
    } else {
        Vec::new()
    };
    label_speakers(&mut lines, &segments);

    let events = params.calendar_events_json.unwrap_or("none");
    let raw_transcript = format_transcript(&lines);
    let tail: String = {
        let count = raw_transcript.chars().count();
        raw_transcript
            .chars()
            .skip(count.saturating_sub(TRANSCRIPT_PROMPT_LIMIT))
            .collect()
    };
    let prompt = format!("Calendar events around the start: {events}\n\nTranscript:\n{tail}");
    let reply = match params
        .model
        .structured(
            config::WORKER_MODEL,
            prompts::MEETING_NOTES,
            &prompt,
            Duration::from_secs(240),
        )
        .await
    {
        Ok(val) => val,
        Err(err) => {
            Log::write(&format!("meeting: summary failed: {err}"));
            Value::Object(serde_json::Map::new())
        }
    };
    apply_speaker_names(&mut lines, &reply);
    render_and_save_notes(&params, folder_name, duration, &lines, &reply)
}

fn render_and_save_notes(
    params: &WriteNotesParams<'_>,
    folder_name: &str,
    duration: u64,
    lines: &[TranscriptLine],
    reply: &Value,
) -> String {
    let title = reply
        .get("title")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map_or_else(
            || format!("Call on {}", stamp(params.started_at, "%-d %b %H:%M")),
            str::to_owned,
        );
    let summary = reply
        .get("summary")
        .and_then(Value::as_str)
        .unwrap_or("No summary: the model could not be reached. The transcript is saved.");
    let decisions = extract_decisions(reply);
    let actions = extract_actions(reply);
    let people = distinct_others(lines);
    let with_str = if people.is_empty() {
        "nobody else".to_owned()
    } else {
        people.join(", ")
    };
    let when = stamp(params.started_at, "%-d %b %Y %H:%M");
    let rendered = format!(
        "# {title}\n{when} \u{00b7} {duration} min \u{00b7} with {with_str}\n\n\
         ## Summary\n{summary}\n\n## Decisions\n{}\n## Action items\n{}\n## Transcript\n{}\n",
        render_bullets(&decisions),
        render_bullets(&actions),
        format_transcript(lines)
    );
    let _written = fs::write(params.folder.join("transcript.md"), rendered);
    let rel_path = format!("meetings/{folder_name}/transcript.md");
    let mut note_text = format!("Meeting on {when}, {duration} min, with {with_str}. {summary}");
    if !decisions.is_empty() {
        let _w = write!(note_text, " Agreed: {}.", decisions.join("; "));
    }
    if !actions.is_empty() {
        let _w = write!(note_text, " Action items: {}.", actions.join("; "));
    }
    let _w = write!(note_text, " Full transcript: {rel_path}.");
    let _added = params.memory.add(
        "meeting",
        &note_text,
        Some(&format!("Meeting: {title}")),
        false,
    );
    Log::write(&format!("meeting: saved {rel_path}"));
    format!("Saved meeting notes: {title}.")
}

fn apply_speaker_names(lines: &mut [TranscriptLine], reply: &Value) {
    let Some(speakers) = reply.get("speakers").and_then(Value::as_object) else {
        return;
    };
    for line in lines {
        if let Some(renamed) = speakers
            .get(&line.speaker)
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            renamed.clone_into(&mut line.speaker);
        }
    }
}

fn extract_decisions(reply: &Value) -> Vec<String> {
    reply
        .get("decisions")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(Value::as_str)
                .map(str::to_owned)
                .collect()
        })
        .unwrap_or_default()
}

fn extract_actions(reply: &Value) -> Vec<String> {
    reply
        .get("action_items")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|item| {
                    let task = item.get("task").and_then(Value::as_str)?;
                    if task.is_empty() {
                        return None;
                    }
                    let owner = item
                        .get("owner")
                        .and_then(Value::as_str)
                        .filter(|s| !s.is_empty())
                        .map_or_else(String::new, |o| format!("{o}: "));
                    let due = item
                        .get("due")
                        .and_then(Value::as_str)
                        .filter(|s| !s.is_empty())
                        .map_or_else(String::new, |d| format!(" ({d})"));
                    Some(format!("{owner}{task}{due}"))
                })
                .collect()
        })
        .unwrap_or_default()
}

fn distinct_others(lines: &[TranscriptLine]) -> Vec<String> {
    let mut people = Vec::new();
    for line in lines {
        if line.speaker != "Me" && !people.contains(&line.speaker) {
            people.push(line.speaker.clone());
        }
    }
    people
}

fn render_bullets(items: &[String]) -> String {
    if items.is_empty() {
        return "- none\n".to_owned();
    }
    let mut out = String::new();
    for item in items {
        let _w = writeln!(out, "- {item}");
    }
    out
}
