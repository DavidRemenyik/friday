use super::state::{OnboardingState, default_starter_agents};
use super::types::{InterviewLine, OnboardingStage, StarterAgent, TutorialStep};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InterviewPair {
    pub question: String,
    pub answer: String,
}

impl OnboardingState {
    pub fn answered_interview_pairs(&self) -> Vec<InterviewPair> {
        let mut pairs = Vec::new();
        let mut last_question: Option<String> = None;
        for line in &self.interview_transcript {
            if line.from_friday {
                last_question = Some(line.text.clone());
            } else {
                pairs.push(InterviewPair {
                    question: last_question.clone().unwrap_or_default(),
                    answer: line.text.clone(),
                });
            }
        }
        pairs
    }

    pub fn submit_interview_answer(&mut self, answer: &str) -> Option<String> {
        let trimmed = answer.trim();
        if trimmed.is_empty() || self.interview_done {
            return None;
        }
        let id = self.alloc_line_id();
        self.interview_transcript.push(InterviewLine {
            id,
            from_friday: false,
            text: trimmed.to_owned(),
        });
        Some(trimmed.to_owned())
    }

    pub fn stream_interview(&mut self, from_friday: bool, text: &str) {
        if self.stage != OnboardingStage::Tutorial(TutorialStep::FridayInterview)
            || self.interview_done
        {
            return;
        }
        let trimmed = text.trim();
        if trimmed.is_empty() || trimmed.starts_with("[App]") {
            return;
        }
        self.settle_interview_line(from_friday, trimmed);
    }

    pub fn note_interview_exchange(&mut self, user: &str, friday: &str) {
        if self.interview_done {
            return;
        }
        let user = user.trim();
        let friday = friday.trim();
        if !user.is_empty() && !user.starts_with("[App]") {
            self.settle_interview_line(false, user);
        }
        if !friday.is_empty() {
            self.settle_interview_line(true, friday);
        }
        self.clear_live_lines();
    }

    fn settle_interview_line(&mut self, from_friday: bool, text: &str) {
        let existing_id = self.live_line_id_mut(from_friday).clone();
        if let Some(id) = existing_id
            && let Some(line) = self.interview_transcript.iter_mut().find(|l| l.id == id)
        {
            text.clone_into(&mut line.text);
            return;
        }
        let id = self.alloc_line_id();
        *self.live_line_id_mut(from_friday) = Some(id.clone());
        self.interview_transcript.push(InterviewLine {
            id,
            from_friday,
            text: text.to_owned(),
        });
    }

    pub fn finish_interview(&mut self) -> Option<Vec<InterviewPair>> {
        if self.interview_done || !self.interview_transcript.iter().any(|l| !l.from_friday) {
            return None;
        }
        self.interview_done = true;
        self.completed_tutorial_steps
            .insert(TutorialStep::FridayInterview);
        self.build_starter_cast_from_interview();
        self.take_unsaved_interview_pairs()
    }

    pub fn skip_interview(&mut self) -> Option<Vec<InterviewPair>> {
        let pairs = self.take_unsaved_interview_pairs();
        self.interview_done = true;
        self.completed_tutorial_steps
            .insert(TutorialStep::FridayInterview);
        self.enter_tutorial(TutorialStep::DrawDemo);
        pairs
    }

    fn take_unsaved_interview_pairs(&mut self) -> Option<Vec<InterviewPair>> {
        if self.interview_saved() {
            return None;
        }
        let pairs = self.answered_interview_pairs();
        if pairs.is_empty() {
            return None;
        }
        self.mark_interview_saved();
        Some(pairs)
    }

    pub fn build_starter_cast_from_interview(&mut self) {
        let joined = self
            .interview_transcript
            .iter()
            .filter(|l| !l.from_friday)
            .map(|l| l.text.as_str())
            .collect::<Vec<_>>()
            .join(" ")
            .to_ascii_lowercase();
        let mut agents = default_starter_agents();
        let is_dev = joined.contains("code")
            || joined.contains("app")
            || joined.contains("dev")
            || joined.contains("swift")
            || joined.contains("rust");
        if is_dev {
            agents.push(StarterAgent {
                id: "dev-copilot".to_owned(),
                name: "Patch".to_owned(),
                role: "Code & PR helper".to_owned(),
                one_liner: "Reviews diffs, tracks issues, and keeps your local builds moving."
                    .to_owned(),
                greeting: "Hey! I'm Patch. Point me at a repo or bug and I'll dig in.".to_owned(),
                suggested_ask: "Review my latest branch changes and spot edge cases".to_owned(),
                accent_hex: "#10b981".to_owned(),
                is_personalized: true,
                character_index: 2,
            });
        } else {
            agents.push(StarterAgent {
                id: "daily-brief".to_owned(),
                name: "Sunny".to_owned(),
                role: "Daily organizer".to_owned(),
                one_liner: "Turns messy notes, emails, and ideas into a clean plan every morning."
                    .to_owned(),
                greeting: "Hey! I'm Sunny. Tell me what's on your plate and I'll line it up."
                    .to_owned(),
                suggested_ask: "Draft my morning priorities and clear my inbox noise".to_owned(),
                accent_hex: "#10b981".to_owned(),
                is_personalized: true,
                character_index: 2,
            });
        }
        agents.push(StarterAgent {
            id: "study-coach".to_owned(),
            name: "Spark".to_owned(),
            role: "Visual tutor".to_owned(),
            one_liner:
                "Draws diagrams and step-by-step walkthroughs right over whatever you're learning."
                    .to_owned(),
            greeting: "Hey! I'm Spark. Ask me how anything on your screen works.".to_owned(),
            suggested_ask: "Walk me through the app I have open right now".to_owned(),
            accent_hex: "#f59e0b".to_owned(),
            is_personalized: true,
            character_index: 3,
        });
        self.starter_agents = agents;
    }
}

#[derive(Debug, Default, Clone)]
pub struct ControlDoubleTap {
    control_down: bool,
    tainted: bool,
    press_time: Option<f64>,
    last_tap_up: Option<f64>,
}

impl ControlDoubleTap {
    const MAX_TAP_DURATION: f64 = 0.35;
    const MAX_GAP: f64 = 0.40;

    pub fn flags_changed(&mut self, control: bool, other_modifiers: bool, time: f64) -> bool {
        if other_modifiers {
            self.tainted = true;
            self.last_tap_up = None;
        }
        if control && !self.control_down {
            self.control_down = true;
            self.tainted = other_modifiers;
            self.press_time = Some(time);
            return false;
        }
        if !control && self.control_down {
            self.control_down = false;
            let press = self.press_time.take();
            let was_tainted = self.tainted;
            self.tainted = false;
            if was_tainted {
                self.last_tap_up = None;
                return false;
            }
            let Some(pressed_at) = press else {
                return false;
            };
            if time - pressed_at > Self::MAX_TAP_DURATION {
                self.last_tap_up = None;
                return false;
            }
            if let Some(prev_up) = self.last_tap_up
                && time - prev_up <= Self::MAX_GAP
            {
                self.last_tap_up = None;
                return true;
            }
            self.last_tap_up = Some(time);
        }
        false
    }

    pub fn other_key(&mut self) {
        self.tainted = true;
        self.last_tap_up = None;
    }
}
