use std::sync::Arc;
use std::time::Instant;

use serde_json::Value;
use tokio::task::JoinHandle;

use super::desk::FridayAgents;
use super::runner::Subagents;
use super::types::{AgentTurn, LaunchOutcome, Stage};

impl Subagents {
    pub(super) fn push_work(&self, handle: JoinHandle<()>) {
        self.lock().work.push(handle);
    }

    pub async fn idle(&self) {
        loop {
            let next = {
                let mut st = self.lock();
                if st.work.is_empty() {
                    None
                } else {
                    Some(st.work.remove(0))
                }
            };
            let Some(handle) = next else { break };
            let _joined = handle.await;
        }
    }

    pub(super) fn run_job(self: &Arc<Self>, id: String, arguments: Vec<String>) {
        let (runner, folder) = {
            let st = self.lock();
            let Some(job) = st.jobs.iter().find(|j| j.id == id) else {
                return;
            };
            (job.runner.clone(), job.folder.clone())
        };
        if let Some(runner_id) = runner {
            let me = Arc::clone(self);
            let turn_runner = self.lock().turn_runner.clone();
            let handle = tokio::spawn(async move {
                let reply = match turn_runner {
                    Some(tr) => {
                        let args = arguments;
                        tokio::task::spawn_blocking(move || tr.turn(&runner_id, &args, &folder))
                            .await
                            .unwrap_or_else(|err| serde_json::json!({ "error": err.to_string() }))
                    }
                    None => serde_json::json!({
                        "error": "No plugin turn runner is configured for this hand-off."
                    }),
                };
                let turn = reply.get("turn").map_or_else(
                    || {
                        let err = reply
                            .get("error")
                            .and_then(Value::as_str)
                            .unwrap_or("The extension running this hand-off gave no answer.");
                        AgentTurn::simple("failed", "", err)
                    },
                    AgentTurn::from_json,
                );
                me.finish_job(&id, turn).await;
            });
            self.push_work(handle);
            return;
        }
        let Some(desk) = self.configured_desk() else {
            let me = Arc::clone(self);
            let handle = tokio::spawn(async move {
                me.finish_job(
                    &id,
                    AgentTurn::simple("failed", "", "Friday Agents Chat is not installed."),
                )
                .await;
            });
            self.push_work(handle);
            return;
        };
        let me = Arc::clone(self);
        let handle = tokio::spawn(async move {
            let launched = desk.launch(&arguments).await;
            if !me.adopt(&id, &launched) {
                me.finish_job(&id, AgentTurn::simple("failed", "", &launched.error))
                    .await;
                return;
            }
            me.watch_job(id, desk).await;
        });
        self.push_work(handle);
    }

    pub(super) fn adopt(&self, id: &str, launched: &LaunchOutcome) -> bool {
        if !launched.error.is_empty() {
            return false;
        }
        {
            let mut st = self.lock();
            let Some(job) = st.jobs.iter_mut().find(|j| j.id == id) else {
                return false;
            };
            if !launched.thread_id.is_empty() {
                job.thread_id.clone_from(&launched.thread_id);
            }
            job.run_id = (!launched.run_id.is_empty()).then(|| launched.run_id.clone());
        }
        self.save_jobs();
        self.sync_zoo();
        true
    }

    pub(super) fn spawn_watch(self: &Arc<Self>, id: String, desk: FridayAgents) {
        let me = Arc::clone(self);
        let handle = tokio::spawn(async move {
            me.watch_job(id, desk).await;
        });
        self.push_work(handle);
    }

    pub(super) fn spawn_follow(self: &Arc<Self>, id: String, desk: FridayAgents) {
        let me = Arc::clone(self);
        let _detached = tokio::spawn(async move {
            me.watch_job(id, desk).await;
        });
    }

    pub(super) async fn watch_job(self: &Arc<Self>, id: String, desk: FridayAgents) {
        let initial = {
            let st = self.lock();
            st.jobs
                .iter()
                .find(|j| j.id == id)
                .filter(|j| {
                    j.stage == Stage::Working
                        || (j.stage == Stage::Question
                            && j.runner.is_none()
                            && !j.request_id.is_empty())
                })
                .map(|j| {
                    (
                        j.stage,
                        j.request_id.clone(),
                        st.check_interval,
                        st.done_delay,
                    )
                })
        };
        let Some((mut stage, request, check_interval, done_delay)) = initial else {
            return;
        };
        let mut ended_at: Option<Instant> = None;
        loop {
            let thread_id = {
                let st = self.lock();
                st.jobs
                    .iter()
                    .find(|j| j.id == id)
                    .filter(|j| {
                        j.stage == stage && j.request_id == request && !j.thread_id.is_empty()
                    })
                    .map(|j| j.thread_id.clone())
            };
            let Some(thread_id) = thread_id else {
                return;
            };
            let progress = desk.check(&thread_id).await;
            let Some(step) = self.apply_watch_progress(
                &id,
                &mut stage,
                &request,
                done_delay,
                &mut ended_at,
                progress,
            ) else {
                return;
            };
            if step.resumed_working {
                self.save_jobs();
                self.refresh_head(&id);
                self.sync_zoo();
            }
            if let Some(text) = step.live_text {
                self.update_live_output(&id, &text);
            }
            if let Some(turn) = step.turn {
                self.finish_job(&id, turn).await;
                let still_question = self
                    .lock()
                    .jobs
                    .iter()
                    .any(|j| j.id == id && j.stage == Stage::Question);
                if still_question {
                    self.spawn_follow(id, desk);
                }
                return;
            }
            if check_interval.is_zero() {
                tokio::task::yield_now().await;
            } else {
                tokio::time::sleep(check_interval).await;
            }
        }
    }
}
