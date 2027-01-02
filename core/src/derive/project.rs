use super::{Settle, agent, going, matter, order};
use crate::wire::basic::Whole;
use crate::wire::projects::{Actions, DevelopmentWeek, ListedRun, LoopResult, Project, Repository};

/// Runs that are over, in the history of a project.
const PAST: usize = 24;

impl Settle for Project {
    fn settle(&mut self) {
        self.repositories.iter_mut().for_each(Repository::settle);
        self.needs.iter_mut().flatten().for_each(|need| need.settle());
        let places = &self.repositories;
        self.is_known = places.iter().all(|place| place.is_known);
        self.problem = first(places.iter().map(|place| &place.problem));
        self.about = first(places.iter().filter_map(|place| place.development.as_ref()).map(|each| &each.about));
        self.actions = actions(places);
        self.weeks = weeks(places);
        self.agents = agent::agents(self);
        self.going = going::going(self);
        self.matters = matter::matters(self);
        self.is_busy = !self.going.is_empty();
        self.is_failing = self.repositories.iter().any(|place| !place.failing.is_empty())
            || self.agents.iter().any(|agent| agent.latest().is_some_and(|work| !work.run.fine));
    }
}

impl Settle for ListedRun {
    fn settle(&mut self) {
        self.run.settle();
    }
}

impl Settle for LoopResult {}

fn first<'a>(mut words: impl Iterator<Item = &'a String>) -> String {
    words.find(|each| !each.is_empty()).cloned().unwrap_or_default()
}

fn actions(places: &[Repository]) -> Actions {
    let known: Vec<_> = places.iter().filter_map(|place| place.actions.workflows.as_ref()).collect();
    let mut past: Vec<_> = places.iter().flat_map(|place| place.actions.past.iter().cloned()).collect();
    past.sort_by(|one, other| order(other.started.0, one.started.0));
    past.truncate(PAST);
    Actions {
        workflows: (!known.is_empty()).then(|| known.into_iter().flatten().cloned().collect()),
        past,
        // Files belong to one repository, and say nothing beside those of another.
        flows: None,
        problem: first(places.iter().map(|place| &place.actions.problem)),
    }
}

fn weeks(places: &[Repository]) -> Vec<DevelopmentWeek> {
    let told = places.iter().filter_map(|place| place.development.as_ref()).map(|each| &each.weeks);
    told.filter(|weeks| !weeks.is_empty()).fold(Vec::new(), |mut sum, weeks| {
        if sum.is_empty() {
            return weeks.clone();
        }
        sum.truncate(weeks.len());
        for (week, more) in sum.iter_mut().zip(weeks) {
            week.commits = Whole(week.commits.0 + more.commits.0);
        }
        sum
    })
}
