use std::sync::Arc;
use std::time::Duration;

use serde_json::{Value, json};

use super::runner::Subagents;
use super::types::{ReplyInput, Stage};

impl Subagents {
    pub fn reply(self: &Arc<Self>, input: ReplyInput) {
        let arguments = {
            let mut st = self.lock();
            let Some(job) = st.jobs.iter_mut().find(|j| j.id == input.id) else {
                return;
            };
            if job.stage == Stage::Working {
                return;
            }
            let args = if job.stage == Stage::Question && !job.request_id.is_empty() {
                let mut a = vec![
                    "answer".to_owned(),
                    job.thread_id.clone(),
                    "--request".to_owned(),
                    job.request_id.clone(),
                ];
                if job.approval {
                    let approved = input
                        .answers
                        .get("decision")
                        .and_then(|ans| ans.selected.first())
                        .map(String::as_str)
                        == Some("Approve");
                    a.push("--decision".to_owned());
                    a.push(if approved { "accept" } else { "decline" }.to_owned());
                    if !approved && !input.text.is_empty() {
                        a.push("--feedback".to_owned());
                        a.push(input.text.clone());
                    }
                } else {
                    let mut encoded = serde_json::Map::new();
                    for q in &job.questions {
                        let ans = input.answers.get(&q.id).cloned().unwrap_or_default();
                        let typed = if ans.text.is_empty() {
                            input.text.clone()
                        } else {
                            ans.text
                        };
                        let val = if ans.selected.is_empty() {
                            Value::String(typed)
                        } else if q.multi_select {
                            json!(ans.selected)
                        } else {
                            Value::String(ans.selected.first().cloned().unwrap_or_default())
                        };
                        encoded.insert(q.id.clone(), val);
                    }
                    a.push("--answers".to_owned());
                    a.push(Value::Object(encoded).to_string());
                }
                a
            } else {
                if input.text.is_empty() || job.thread_id.is_empty() {
                    return;
                }
                job.last_ask.clone_from(&input.text);
                vec!["send".to_owned(), job.thread_id.clone(), input.text]
            };
            job.stage = Stage::Working;
            job.questions.clear();
            job.summary.clear();
            args
        };
        self.save_jobs();
        self.refresh_head(&input.id);
        self.sync_zoo();
        self.run_job(input.id, arguments);
    }

    pub fn steer(&self, id: &str, text: &str) {
        let trimmed = text.trim().to_owned();
        if trimmed.is_empty() {
            return;
        }
        let thread_id = self
            .lock()
            .jobs
            .iter()
            .find(|j| j.id == id && j.stage == Stage::Working && !j.thread_id.is_empty())
            .map(|j| j.thread_id.clone());
        if let (Some(tid), Some(desk)) = (thread_id, self.configured_desk()) {
            let handle = tokio::spawn(async move {
                let _ = desk
                    .thread(&["send".to_owned(), tid, trimmed], Duration::from_secs(60))
                    .await;
            });
            self.push_work(handle);
        }
    }

    pub fn mark_read(self: &Arc<Self>, id: &str) {
        let thread_id = {
            let mut st = self.lock();
            let Some(job) = st.jobs.iter_mut().find(|j| j.id == id) else {
                return;
            };
            if job.stage != Stage::Result || job.runner.is_some() || job.thread_id.is_empty() {
                drop(st);
                self.dismiss(id);
                return;
            }
            job.read = Some(true);
            let tid = job.thread_id.clone();
            st.marking.insert(id.to_owned());
            tid
        };
        self.save_jobs();
        self.refresh_head(id);
        self.sync_zoo();
        if let Some(desk) = self.configured_desk() {
            let me = Arc::clone(self);
            let job_id = id.to_owned();
            let handle = tokio::spawn(async move {
                let _ = desk
                    .thread(&["read".to_owned(), thread_id], Duration::from_secs(15))
                    .await;
                me.lock().marking.remove(&job_id);
            });
            self.push_work(handle);
        }
    }

    pub async fn sync_reads(&self) {
        let Some(desk) = self.configured_desk() else {
            return;
        };
        let candidates: Vec<(String, String, Option<bool>)> = {
            let st = self.lock();
            st.jobs
                .iter()
                .filter(|j| {
                    j.stage == Stage::Result
                        && j.runner.is_none()
                        && !j.thread_id.is_empty()
                        && !st.marking.contains(&j.id)
                })
                .map(|j| (j.id.clone(), j.thread_id.clone(), j.read))
                .collect()
        };
        for (job_id, thread_id, prev_read) in candidates {
            let Some((unread, archived)) = desk.read_state(&thread_id).await else {
                continue;
            };
            let action = {
                let mut st = self.lock();
                if st.marking.contains(&job_id) {
                    continue;
                }
                let Some(job) = st.jobs.iter_mut().find(|j| j.id == job_id) else {
                    continue;
                };
                if job.stage != Stage::Result || job.read != prev_read {
                    continue;
                }
                if archived && job.read == Some(true) {
                    Some(true)
                } else if unread == (job.read == Some(true)) {
                    job.read = Some(!unread);
                    Some(false)
                } else {
                    None
                }
            };
            match action {
                Some(true) => self.dismiss(&job_id),
                Some(false) => {
                    self.save_jobs();
                    self.refresh_head(&job_id);
                    self.sync_zoo();
                }
                None => {}
            }
        }
    }

    pub fn dismiss(&self, id: &str) {
        {
            let mut st = self.lock();
            st.jobs.retain(|j| j.id != id);
            st.live_progress.remove(id);
            st.heads.remove(id);
        }
        self.sync_zoo();
        self.save_jobs();
    }
}
