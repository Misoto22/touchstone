use super::activity::Activity;
use crate::wire::projects::{Workflow, WorkflowState};

impl Workflow {
    pub fn is_going(&self) -> bool {
        self.finished.is_none() && matches!(self.state, WorkflowState::Queued | WorkflowState::Running)
    }

    pub(crate) fn settle(&mut self) {
        self.step = self.step_name();
        self.activity = Activity::of(&self.step).or_else(|| Activity::of(&self.name)).unwrap_or(Activity::Checking);
        self.share = (self.total.0 > 0).then(|| self.done.0 as f64 / self.total.0 as f64);
        let runs = self.is_going() && self.state == WorkflowState::Running;
        self.due = self.usual.filter(|_| runs).map(|usual| self.started.after(usual));
    }

    fn step_name(&self) -> String {
        match self.now.strip_prefix("Run ").and_then(|action| action.rsplit_once('@')) {
            Some((name, commit)) if !commit.contains(' ') => name.to_owned(),
            _ => self.now.clone(),
        }
    }
}

/// The latest run of each.
pub(crate) fn latest<'a>(all: impl Iterator<Item = &'a Workflow>) -> Vec<Workflow> {
    let mut all: Vec<&Workflow> = all.collect();
    all.sort_by(|one, other| super::order(other.started.0, one.started.0));
    let mut seen = std::collections::HashSet::new();
    all.into_iter().filter(|each| seen.insert(each.name.as_str())).cloned().collect()
}
