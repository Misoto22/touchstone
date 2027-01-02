use super::activity::Activity;
use crate::wire::basic::{Time, Whole};
use crate::wire::projects::{Run, Stage, StageState};

/// Where a step stands on the clock of its run. What is not measured yet is what such steps usually take.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StepTime {
    pub state: StageState,
    pub started: Option<Time>,
    pub ended: Option<Time>,
    pub about_start: Option<Time>,
    pub about_end: Option<Time>,
}

/// How far a run is at one moment.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunClock {
    /// From 0 to 1: each step counts for as long as it usually takes. Never full while it goes on.
    pub share: f64,
    /// About when it ends. Nil until every step left has been measured once.
    pub end: Option<Time>,
    /// Of the step it is at, counted from 1.
    pub number: Option<Whole>,
    pub steps: Vec<StepTime>,
}

impl Run {
    /// What runs for a person's own request go by.
    pub const REQUEST: &str = "task";
    /// What brings packages up to date goes by.
    pub const UPGRADE: &str = "upgrade";

    pub fn is_running(&self) -> bool {
        self.outcome.is_none()
    }

    pub fn current(&self) -> Option<&Stage> {
        self.stages.iter().find(|stage| stage.state == StageState::Running)
    }

    pub(crate) fn settle(&mut self) {
        self.activity = Activity::of_run(self);
    }

    fn share(&self, now: Time) -> f64 {
        if !self.is_running() {
            return 1.0;
        }
        let known: Vec<f64> = self.stages.iter().filter_map(|stage| stage.usual).filter(|usual| *usual > 0.0).collect();
        // Before anything was measured, all steps count alike.
        let typical = if known.is_empty() { 1.0 } else { known.iter().sum::<f64>() / known.len() as f64 };
        let (mut total, mut done) = (0.0, 0.0);
        for stage in &self.stages {
            let weight = stage.usual.map_or(typical, |usual| usual.max(1.0));
            total += weight;
            done += match (stage.state, stage.started, stage.usual) {
                (StageState::Done, ..) => weight,
                (StageState::Running, Some(started), Some(_)) => {
                    weight * (now.since(started) / weight).clamp(0.0, 0.95)
                }
                _ => 0.0,
            };
        }
        if total > 0.0 { (done / total).min(0.99) } else { 0.0 }
    }

    fn steps(&self, now: Time) -> Vec<StepTime> {
        let mut next: Option<Time> = None;
        let mut steps = Vec::with_capacity(self.stages.len());
        for stage in &self.stages {
            let state = stage.state;
            steps.push(match state {
                StageState::Done | StageState::Failed => {
                    next = stage.started.zip(stage.seconds).map(|(started, seconds)| started.after(seconds));
                    StepTime { state, started: stage.started, ended: next.or(stage.started), ..Default::default() }
                }
                StageState::Running => {
                    // One that takes longer than usual is about to end, for all that is known.
                    next =
                        stage.started.zip(stage.usual).map(|(started, usual)| Time(started.after(usual).0.max(now.0)));
                    StepTime { state, started: stage.started.or(Some(now)), about_end: next, ..Default::default() }
                }
                StageState::Ahead | StageState::Skipped | StageState::Other => {
                    let from = next;
                    next = from.zip(stage.usual).map(|(from, usual)| from.after(usual));
                    StepTime { state, about_start: from, about_end: next, ..Default::default() }
                }
            });
        }
        steps
    }
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn run_clock(run: &Run, now: Time) -> RunClock {
    let steps = run.steps(now);
    RunClock {
        share: run.share(now),
        end: steps.last().and_then(|step| step.about_end),
        number: run.stages.iter().position(|stage| stage.state == StageState::Running).map(|at| Whole(at as i64 + 1)),
        steps,
    }
}
