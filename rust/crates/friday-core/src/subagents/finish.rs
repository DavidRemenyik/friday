use std::fs;
use std::time::{Duration, Instant, SystemTime};

use crate::agent_bridge::format::fallback_summary;
use crate::agent_bridge::types::{IslandPromptItem, PromptKind};
use crate::log::Log;

use super::context::{agent_label, build_summary_prompt};
use super::runner::Subagents;
use super::types::{AgentTurn, CheckProgress, HeadSnapshot, Stage};

#[derive(Default)]
pub(super) struct WatchStep {
    pub(super) turn: Option<AgentTurn>,
    pub(super) resumed_working: bool,
    pub(super) live_text: Option<String>,
}

impl Subagents {
    pub(super) fn apply_watch_progress(
        &self,
        id: &str,
        stage: &mut Stage,
        request: &str,
        done_delay: Duration,
        ended_at: &mut Option<Instant>,
        progress: CheckProgress,
    ) -> Option<WatchStep> {
        let mut st = self.lock();
        let job = st.jobs.iter_mut().find(|j| j.id == id)?;
        if job.stage != *stage || job.request_id != request {
            return None;
        }
        let mut step = WatchStep::default();
        if *stage == Stage::Question {
            if !progress.closed
                && !progress.run.is_empty()
                && progress.turn.as_ref().map(|t| t.request_id.as_str()) != Some(request)
            {
                step.turn = progress.turn;
                if step.turn.is_none() {
                    job.stage = Stage::Working;
                    job.questions.clear();
                    *stage = Stage::Working;
                    step.resumed_working = true;
                }
            }
        } else if progress.closed {
            step.turn = progress.turn;
        } else {
            if job.run_id.as_deref() == Some(progress.run.as_str()) {
                job.run_id = None;
            }
            if job.run_id.is_none() {
                if !progress.output.is_empty() {
                    step.live_text = Some(progress.output);
                }
                if let Some(next) = progress.turn
                    && (next.request_id.is_empty() || next.request_id != request)
                {
                    let ready_now = next.status == "waiting"
                        || done_delay.is_zero()
                        || ended_at.is_some_and(|t| t.elapsed() >= done_delay);
                    if ready_now {
                        step.turn = Some(next);
                    } else if ended_at.is_none() {
                        *ended_at = Some(Instant::now());
                    }
                } else {
                    *ended_at = None;
                }
            }
        }
        Some(step)
    }
    pub(super) async fn finish_job(&self, id: &str, turn: AgentTurn) {
        let (job_snapshot, stage, text, plain, observer) = {
            let mut st = self.lock();
            let Some(job) = st.jobs.iter_mut().find(|j| j.id == id) else {
                return;
            };
            if !turn.thread_id.is_empty() {
                job.thread_id.clone_from(&turn.thread_id);
            }
            job.run_id = None;
            job.request_id.clone_from(&turn.request_id);
            job.approval = turn.approval;

            let (stage, text) = if !turn.questions.is_empty() {
                let joined = turn
                    .questions
                    .iter()
                    .map(|q| q.question.as_str())
                    .collect::<Vec<_>>()
                    .join("\n");
                (Stage::Question, joined)
            } else if turn.status == "completed" {
                (Stage::Result, turn.reply.clone())
            } else {
                let err = if turn.error.is_empty() {
                    format!("The agent stopped ({}).", turn.status)
                } else {
                    turn.error.clone()
                };
                (Stage::Problem, err)
            };
            Log::write(&format!("subagents: {} -> {}", job.title, stage.as_str()));
            let plain = match stage {
                Stage::Result => fallback_summary(&text, &job.title),
                Stage::Question => String::new(),
                Stage::Problem | Stage::Working => text.chars().take(360).collect(),
            };
            job.stage = stage;
            job.questions = turn.questions;
            job.summary.clone_from(&plain);
            job.read = None;
            (job.clone(), stage, text, plain, st.observer.clone())
        };
        self.save_jobs();
        self.refresh_head(id);
        self.sync_zoo();

        if stage == Stage::Problem
            && let Some(obs) = observer
        {
            obs.on_problem(&format!(
                "The hand-off \"{}\" failed: {plain}",
                job_snapshot.title
            ));
        }
        if stage == Stage::Question {
            return;
        }
        let summarizer = self.lock().summarizer.clone();
        let Some(summarizer) = summarizer else {
            return;
        };
        let prompt = build_summary_prompt(&job_snapshot, stage, &text);
        let Some(summary) = summarizer.summarize(&prompt).await else {
            return;
        };
        let updated = {
            let mut st = self.lock();
            if let Some(job) = st.jobs.iter_mut().find(|j| j.id == id)
                && job.stage == stage
                && job.summary == plain
            {
                job.summary = summary;
                true
            } else {
                false
            }
        };
        if updated {
            self.save_jobs();
            self.refresh_head(id);
            self.sync_zoo();
        }
    }

    pub(super) fn refresh_head(&self, id: &str) {
        let mut st = self.lock();
        let Some(job) = st.jobs.iter().find(|j| j.id == id).cloned() else {
            st.heads.remove(id);
            return;
        };
        let thinking = job.stage == Stage::Working;
        if job.stage == Stage::Working || job.read == Some(true) {
            st.heads.insert(
                job.id.clone(),
                HeadSnapshot {
                    id: job.id,
                    thinking,
                    prompts: Vec::new(),
                    can_leave_unread: true,
                },
            );
            return;
        }
        st.live_progress.remove(&job.id);
        let line = if job.stage == Stage::Question {
            job.questions
                .first()
                .map_or(job.summary.as_str(), |q| q.question.as_str())
        } else {
            job.summary.as_str()
        };
        let preview: String = line.chars().take(140).collect();
        let item = IslandPromptItem {
            id: job.id.clone(),
            kind: if job.stage == Stage::Question {
                PromptKind::AgentQuestion
            } else {
                PromptKind::AgentFinished
            },
            agent: agent_label(&job.agent),
            session_id: job.thread_id,
            session_title: job.title,
            cwd: job.folder,
            surface: "desktop".to_owned(),
            preview,
            summary: job.summary,
            questions: job.questions,
            created_at: SystemTime::now(),
        };
        st.heads.insert(
            job.id.clone(),
            HeadSnapshot {
                id: job.id,
                thinking: false,
                prompts: vec![item],
                can_leave_unread: true,
            },
        );
    }

    pub(super) fn save_jobs(&self) {
        let jobs = self.jobs();
        if let Some(parent) = self.file.parent()
            && let Err(err) = fs::create_dir_all(parent)
        {
            Log::write(&format!("subagents: create dir failed: {err}"));
        }
        match serde_json::to_vec(&jobs) {
            Ok(bytes) => {
                let tmp = self.file.with_extension("json.tmp");
                if let Err(err) =
                    fs::write(&tmp, &bytes).and_then(|()| fs::rename(&tmp, &self.file))
                {
                    Log::write(&format!("subagents: save failed: {err}"));
                }
            }
            Err(err) => Log::write(&format!("subagents: encode failed: {err}")),
        }
    }
}
