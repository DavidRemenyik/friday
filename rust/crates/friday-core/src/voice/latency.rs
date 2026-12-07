use std::fs;
use std::io;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};
use tempfile::NamedTempFile;
use thiserror::Error;
use uuid::{Builder, Uuid};

use crate::FridayHome;

const LIMIT: usize = 20;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum PhaseKind {
    Stt,
    Prime,
    Llm,
    Tools,
    Vision,
    Tts,
    Cloud,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Milliseconds(pub i64);

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Timestamp(pub f64);

impl From<chrono::DateTime<chrono::Utc>> for Timestamp {
    fn from(date: chrono::DateTime<chrono::Utc>) -> Self {
        const UNIX_TO_FOUNDATION: i64 = 978_307_200;
        let seconds = date.timestamp().saturating_sub(UNIX_TO_FOUNDATION);
        #[expect(
            clippy::cast_precision_loss,
            reason = "Swift Date encodes seconds since 2001 as a double"
        )]
        let seconds = seconds as f64;
        Self(seconds + f64::from(date.timestamp_subsec_nanos()) / 1e9)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Phase {
    pub id: Uuid,
    pub kind: PhaseKind,
    pub start_ms: Milliseconds,
    pub duration_ms: Milliseconds,
}

impl Phase {
    pub const fn new(
        id: Uuid,
        kind: PhaseKind,
        start: Milliseconds,
        duration: Milliseconds,
    ) -> Self {
        Self {
            id,
            kind,
            start_ms: Milliseconds(if start.0 < 0 { 0 } else { start.0 }),
            duration_ms: Milliseconds(if duration.0 < 1 { 1 } else { duration.0 }),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Turn {
    pub id: Uuid,
    pub timestamp: Timestamp,
    pub mode: String,
    pub model: String,
    pub total_ms: Milliseconds,
    pub phases: Vec<Phase>,
}

#[derive(Debug)]
pub struct TurnDetails {
    pub mode: String,
    pub model: String,
    pub total: Milliseconds,
    pub phases: Vec<Phase>,
}

impl Turn {
    pub fn new(id: Uuid, timestamp: Timestamp, details: TurnDetails) -> Self {
        Self {
            id,
            timestamp,
            mode: details.mode,
            model: details.model,
            total_ms: Milliseconds(details.total.0.max(1)),
            phases: details.phases,
        }
    }
}

pub fn new_id() -> Result<Uuid, LatencyError> {
    let mut bytes = [0; 16];
    getrandom::fill(&mut bytes).map_err(LatencyError::Id)?;
    Ok(Builder::from_random_bytes(bytes).into_uuid())
}

#[derive(Debug, Error)]
pub enum LatencyError {
    #[error("could not generate latency record ID: {0}")]
    Id(getrandom::Error),
    #[error("latency history I/O failed")]
    Io(#[from] io::Error),
    #[error("latency history JSON is invalid")]
    Json(#[from] serde_json::Error),
}

#[derive(Debug)]
pub struct LatencyTracker {
    path: PathBuf,
    turns: Vec<Turn>,
}

impl LatencyTracker {
    pub fn load(home: &FridayHome) -> Result<Self, LatencyError> {
        let path = home.join("latency.json");
        let mut turns: Vec<Turn> = match fs::read(&path) {
            Ok(data) => serde_json::from_slice(&data)?,
            Err(error) if error.kind() == io::ErrorKind::NotFound => Vec::new(),
            Err(error) => return Err(error.into()),
        };
        turns.truncate(LIMIT);
        Ok(Self { path, turns })
    }

    pub fn turns(&self) -> &[Turn] {
        &self.turns
    }

    pub fn record(&mut self, turn: Turn) -> Result<(), LatencyError> {
        let mut next = Vec::with_capacity(LIMIT);
        next.push(turn);
        next.extend(self.turns.iter().take(LIMIT - 1).cloned());
        let parent = self
            .path
            .parent()
            .unwrap_or_else(|| std::path::Path::new("."));
        fs::create_dir_all(parent)?;
        let mut file = NamedTempFile::new_in(parent)?;
        serde_json::to_writer(&mut file, &next)?;
        let _persisted = file.persist(&self.path).map_err(|error| error.error)?;
        self.turns = next;
        Ok(())
    }
}
