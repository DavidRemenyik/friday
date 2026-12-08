use std::fs;
use std::path::{Path, PathBuf};

use chrono::{Local, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::FridayError;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LessonRecord {
    pub id: String,
    pub created_at: String,
    pub title: String,
    pub question: String,
    pub canvas_width: u32,
    pub canvas_height: u32,
    pub lines: Vec<String>,
    pub model: String,
}

#[derive(Debug, Clone)]
pub struct LessonStore {
    root: PathBuf,
}

impl LessonStore {
    pub fn new(root: PathBuf) -> Self {
        Self { root }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn saved(&self) -> Vec<PathBuf> {
        let Ok(entries) = fs::read_dir(&self.root) else {
            return Vec::new();
        };
        let mut folders: Vec<PathBuf> = entries
            .flatten()
            .map(|e| e.path())
            .filter(|path| path.join("lesson.json").is_file())
            .collect();
        folders.sort_by(|a, b| a.file_name().cmp(&b.file_name()));
        folders
    }

    pub fn read(folder: &Path) -> Option<LessonRecord> {
        let bytes = fs::read(folder.join("lesson.json")).ok()?;
        serde_json::from_slice(&bytes).ok()
    }

    pub fn latest_matching(&self, name: &str) -> Option<(PathBuf, LessonRecord)> {
        let wanted = name.to_ascii_lowercase();
        let folder = self.saved().into_iter().rev().find(|path| {
            wanted.is_empty()
                || path
                    .file_name()
                    .and_then(|s| s.to_str())
                    .is_some_and(|leaf| leaf.to_ascii_lowercase().contains(&wanted))
        })?;
        let lesson = Self::read(&folder)?;
        Some((folder, lesson))
    }

    pub fn write(
        &self,
        program: &str,
        lines: &[String],
        question: &str,
        picture: Option<&[u8]>,
        canvas: (u32, u32),
        model: &str,
    ) -> Result<(PathBuf, LessonRecord), FridayError> {
        let title = extract_lesson_title(program, question);
        let stamp = Local::now().format("%Y-%m-%d %H.%M.%S").to_string();
        let safe_name = format!("{stamp} {title}").replace(['/', ':', '\\'], "-");
        let target = self.root.join(safe_name);
        fs::create_dir_all(&target)
            .map_err(|err| FridayError::new(format!("create lesson folder failed: {err}")))?;
        let record = LessonRecord {
            id: random_uuid(),
            created_at: Utc::now().to_rfc3339(),
            title,
            question: question.to_owned(),
            canvas_width: canvas.0,
            canvas_height: canvas.1,
            lines: lines.to_vec(),
            model: model.to_owned(),
        };
        let json_bytes = serde_json::to_vec_pretty(&record)
            .map_err(|err| FridayError::new(format!("encode lesson.json failed: {err}")))?;
        fs::write(target.join("lesson.json"), json_bytes)
            .map_err(|err| FridayError::new(format!("write lesson.json failed: {err}")))?;
        fs::write(target.join("program.js"), program.as_bytes())
            .map_err(|err| FridayError::new(format!("write program.js failed: {err}")))?;
        if let Some(jpeg) = picture {
            fs::write(target.join("screen.jpg"), jpeg)
                .map_err(|err| FridayError::new(format!("write screen.jpg failed: {err}")))?;
        }
        Ok((target, record))
    }
}

fn random_uuid() -> String {
    let mut bytes = [0u8; 16];
    let _filled = getrandom::fill(&mut bytes);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    Uuid::from_bytes(bytes).to_string()
}

pub fn statements(text: &str) -> &str {
    let code = if text.starts_with("```") {
        match text.find('\n') {
            Some(idx) => text.get(idx + 1..).unwrap_or(""),
            None => "",
        }
    } else {
        text
    };
    match code.rfind(";\n") {
        Some(idx) => code.get(..idx + 2).unwrap_or(""),
        None => "",
    }
}

pub fn unfenced(text: &str) -> String {
    let mut lines: Vec<&str> = text.trim().lines().collect();
    if lines.first().is_some_and(|l| l.starts_with("```")) {
        lines.remove(0);
    }
    if lines.last().is_some_and(|l| l.starts_with("```")) {
        lines.pop();
    }
    lines.join("\n")
}

pub fn extract_lesson_title(program: &str, fallback_question: &str) -> String {
    if let Some(start) = program.find("lessonTitle(") {
        let rest = program
            .get(start + "lessonTitle(".len()..)
            .unwrap_or("")
            .trim_start();
        let quote = rest.chars().next().filter(|&c| c == '"' || c == '\'');
        if let Some(q) = quote {
            let after = rest.get(1..).unwrap_or("");
            if let Some(end) = after.find(q) {
                let extracted = after.get(..end).unwrap_or("").trim();
                if !extracted.is_empty() {
                    return extracted.to_owned();
                }
            }
        }
    }
    fallback_question.chars().take(48).collect()
}
