use super::{hole, workflow};
use crate::wire::basic::Whole;
use crate::wire::projects::{Change, Repository, WorkflowState};

impl Repository {
    pub(crate) fn settle(&mut self) {
        self.name = self.repository.rsplit('/').next().unwrap_or_default().to_owned();
        self.runs.iter_mut().for_each(|run| run.settle());
        for window in &mut self.allowance {
            let hours = if window.name.starts_with("five_hour") { 5.0 } else { 7.0 * 24.0 };
            window.until = window.seen.after(hours * 3600.0);
            window.is_spent = window.used >= window.limit;
        }
        self.settle_development();
        for each in self.actions.workflows.iter_mut().flatten() {
            each.settle();
        }
        let workflows = self.actions.workflows.as_deref().unwrap_or_default();
        self.latest_workflows = workflow::latest(workflows.iter());
        self.failing = workflow::latest(workflows.iter().filter(|each| !each.proposed));
        self.failing.retain(|each| matches!(each.state, WorkflowState::Failed | WorkflowState::Unstarted));
        self.is_known = self.actions.workflows.is_some()
            && self.development.is_some()
            && [&self.actions.problem, &self.unread, &self.problem].iter().all(|problem| problem.is_empty());
    }

    fn settle_development(&mut self) {
        let Some(development) = &mut self.development else {
            return;
        };
        let since = development.releases.first().map(|release| release.since.unwrap_or_default());
        let count = since.map_or(development.commits.len(), |since| since.0.max(0) as usize);
        for commit in &mut development.commits {
            commit.settle();
        }
        development.news = development.commits.iter().take(count).filter(|commit| commit.is_news).cloned().collect();
        self.unreleased = since.unwrap_or_default();
        self.holes = hole::holes(&development.alerts);
        let (updates, changes): (Vec<Change>, Vec<Change>) =
            development.open.iter().cloned().partition(|change| change.update.is_some());
        self.outdated =
            Whole(updates.iter().filter_map(|change| change.update.as_ref()).map(|update| update.count.0).sum());
        (self.updates, self.changes) = (updates, changes);
    }
}
