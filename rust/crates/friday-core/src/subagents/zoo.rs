use std::collections::{BTreeMap, BTreeSet};

use crate::agent_bridge::progress::{derive_step, parse_progress_counts, read_live_progress};
use crate::agent_bridge::transcript::strip_scaffolding;
use crate::agent_bridge::types::{ConnectedSession, IslandPromptItem};

use super::context::agent_label;
use super::runner::Subagents;
use super::types::{HeadSnapshot, RunningAgentJob, Stage};

impl Subagents {
    pub fn mirror(&self, cards: Vec<IslandPromptItem>) {
        let mut by_session: BTreeMap<String, Vec<IslandPromptItem>> = BTreeMap::new();
        for card in cards {
            by_session
                .entry(card.session_id.clone())
                .or_default()
                .push(card);
        }
        {
            let mut st = self.lock();
            let to_remove: Vec<String> = st
                .heads
                .keys()
                .filter(|k| {
                    k.strip_prefix("session:")
                        .is_some_and(|sid| !by_session.contains_key(sid))
                })
                .cloned()
                .collect();
            for key in to_remove {
                st.heads.remove(&key);
            }
            for (session_id, items) in by_session {
                let id = format!("session:{session_id}");
                st.heads.insert(
                    id.clone(),
                    HeadSnapshot {
                        id,
                        thinking: false,
                        prompts: items,
                        can_leave_unread: false,
                    },
                );
            }
        }
        self.sync_zoo();
    }

    pub fn sync_working_sessions(&self, sessions: Vec<ConnectedSession>) {
        {
            let mut st = self.lock();
            st.working_sessions = sessions
                .into_iter()
                .filter(|s| s.state == "working")
                .collect();
            let active_ids: BTreeSet<String> = st
                .working_sessions
                .iter()
                .map(|s| s.session_id.clone())
                .collect();
            let updates: Vec<(String, String)> = st
                .working_sessions
                .iter()
                .filter(|s| !s.latest_output.is_empty())
                .map(|s| (s.session_id.clone(), s.latest_output.clone()))
                .collect();
            for (sid, out) in updates {
                st.live_progress.entry(sid).or_default().output = out;
            }
            let job_ids: BTreeSet<String> = st.jobs.iter().map(|j| j.id.clone()).collect();
            st.live_progress
                .retain(|k, _| job_ids.contains(k) || active_ids.contains(k));
        }
        self.sync_zoo();
    }

    pub fn update_live_output(&self, id: &str, text: &str) {
        let cleaned = strip_scaffolding(text);
        if cleaned.is_empty() {
            return;
        }
        let chars: Vec<char> = cleaned.chars().collect();
        let start = chars.len().saturating_sub(2000);
        let clipped: String = chars.get(start..).unwrap_or_default().iter().collect();
        let changed = {
            let mut st = self.lock();
            let mut prog = st.live_progress.get(id).cloned().unwrap_or_default();
            prog.output.clone_from(&clipped);
            if let Some((done, total, now)) = parse_progress_counts(&clipped) {
                prog.apply(done, total, &now);
            } else if prog.total_steps == 0 {
                let derived = derive_step(&clipped);
                if !derived.is_empty() {
                    prog.step = derived;
                }
            }
            if st.live_progress.get(id) == Some(&prog) {
                false
            } else {
                st.live_progress.insert(id.to_owned(), prog);
                true
            }
        };
        if changed {
            self.sync_zoo();
        }
    }

    pub async fn poll_live_outputs(&self) {
        let snapshots: Vec<(String, String)> = self
            .lock()
            .working_sessions
            .iter()
            .filter(|s| !s.transcript_path.is_empty())
            .map(|s| (s.session_id.clone(), s.transcript_path.clone()))
            .collect();
        for (sid, path) in snapshots {
            let progress = tokio::task::spawn_blocking(move || read_live_progress(&path))
                .await
                .unwrap_or_default();
            if !progress.output.is_empty()
                || !progress.step.is_empty()
                || progress.progress.is_some()
            {
                let changed = {
                    let mut st = self.lock();
                    let mut next = progress;
                    if next.output.is_empty()
                        && let Some(prev) = st.live_progress.get(&sid)
                    {
                        next.output.clone_from(&prev.output);
                    }
                    if st.live_progress.get(&sid) == Some(&next) {
                        false
                    } else {
                        st.live_progress.insert(sid, next);
                        true
                    }
                };
                if changed {
                    self.sync_zoo();
                }
            }
        }
    }

    pub(super) fn sync_zoo(&self) {
        let (heads, running, observer) = {
            let mut st = self.lock();
            let existing_start: BTreeMap<String, u64> = st
                .running_agents
                .iter()
                .map(|r| (r.id.clone(), r.started_at_epoch_ms))
                .collect();
            let now = Self::now_epoch_ms();
            let mut active = Vec::new();
            for job in &st.jobs {
                if job.stage != Stage::Working {
                    continue;
                }
                let prog = st.live_progress.get(&job.id);
                let step = prog
                    .filter(|p| !p.step.is_empty())
                    .map_or_else(|| "Working…".to_owned(), |p| p.step.clone());
                active.push(RunningAgentJob {
                    id: job.id.clone(),
                    name: job.title.clone(),
                    agent: agent_label(&job.agent),
                    step,
                    latest_output: prog.map_or_else(String::new, |p| p.output.clone()),
                    can_steer: !job.thread_id.is_empty(),
                    step_index: prog.map_or(0, |p| p.step_index),
                    total_steps: prog.map_or(0, |p| p.total_steps),
                    progress: prog.and_then(|p| p.progress),
                    started_at_epoch_ms: existing_start.get(&job.id).copied().unwrap_or(now),
                });
            }
            for session in &st.working_sessions {
                let head_key = format!("session:{}", session.session_id);
                let has_open_prompt = st
                    .heads
                    .get(&head_key)
                    .is_some_and(|h| !h.prompts.is_empty());
                if has_open_prompt {
                    continue;
                }
                let prog = st.live_progress.get(&session.session_id);
                let name = if session.title.is_empty() {
                    session.agent.clone()
                } else {
                    session.title.clone()
                };
                let step = if session.step.is_empty() {
                    prog.filter(|p| !p.step.is_empty())
                        .map_or_else(|| "Working…".to_owned(), |p| p.step.clone())
                } else {
                    session.step.clone()
                };
                let (step_index, total_steps) = if session.total_steps > 0 {
                    (session.step_index, session.total_steps)
                } else {
                    prog.map_or((0, 0), |p| (p.step_index, p.total_steps))
                };
                let latest_output = prog
                    .filter(|p| !p.output.is_empty())
                    .map_or_else(|| session.latest_output.clone(), |p| p.output.clone());
                active.push(RunningAgentJob {
                    id: session.session_id.clone(),
                    name,
                    agent: session.agent.clone(),
                    step,
                    latest_output,
                    can_steer: true,
                    step_index,
                    total_steps,
                    progress: session.progress.or_else(|| prog.and_then(|p| p.progress)),
                    started_at_epoch_ms: existing_start
                        .get(&session.session_id)
                        .copied()
                        .unwrap_or(now),
                });
            }
            st.running_agents.clone_from(&active);
            let heads: Vec<HeadSnapshot> = st.heads.values().cloned().collect();
            (heads, active, st.observer.clone())
        };
        if let Some(obs) = observer {
            obs.on_heads_changed(heads, running);
        }
    }
}
