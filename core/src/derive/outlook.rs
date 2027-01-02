use std::collections::{HashMap, HashSet};

use super::matter::{self, Matter, MatterKind};
use super::order;
use crate::wire::basic::Whole;
use crate::wire::projects::{Allowance, Outcome, Project, Run};

/// All projects that are shown, looked at together.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Outlook {
    /// The most pressing first.
    pub matters: Vec<Matter>,
    /// Projects that need their owner, by the most pressing matter of each.
    pub needing: Vec<String>,
    /// Projects that an agent or a workflow works on.
    pub working: Whole,
    /// Projects of which GitHub has not told everything.
    pub unknown: Whole,
    /// One subscription pays for all, so this is the latest word on each of its windows, the shortest first.
    pub allowance: Vec<Allowance>,
    /// What is worth a notification.
    pub events: Vec<Event>,
    /// Repositories of which everything is known, so that what is not among the events is over.
    pub known: Vec<String>,
}

/// Something worth a notification.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Event {
    /// The single things in it: a workflow, a package, a pull request, how a run ended. Each is told once, for as long as it
    /// lasts, so that one of two failures put right is no news. Each begins with its repository.
    pub facts: Vec<String>,
    pub project: String,
    pub about: EventAbout,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum EventAbout {
    /// What became of a task that somebody set.
    Finished {
        title: String,
        outcome: Outcome,
    },
    Matter(Matter),
}

impl Event {
    fn finished(project: &Project, repository: &str, run: &Run) -> Option<Event> {
        let outcome = run.outcome.filter(|_| run.r#loop == Run::REQUEST && run.follows.is_none())?;
        // Told as what waits for the owner.
        if matches!(outcome, Outcome::Proposed | Outcome::Waiting) {
            return None;
        }
        let word = serde_json::to_value(outcome).ok()?;
        Some(Event {
            facts: vec![format!("{repository} run {} {}", run.id, word.as_str().unwrap_or_default())],
            project: project.name.clone(),
            about: EventAbout::Finished { title: run.title.clone(), outcome },
        })
    }

    fn matter(matter: &Matter) -> Event {
        let place = &matter.repository;
        let facts = match &matter.kind {
            MatterKind::Decide(pull) => vec![format!("{place} decide {}", pull.number.0)],
            MatterKind::Ready(pull) => vec![format!("{place} ready {}", pull.number.0)],
            MatterKind::Stuck(pull) => vec![format!("{place} stuck {}", pull.number.0)],
            MatterKind::Failing(flows) => flows.iter().map(|flow| format!("{place} fails {}", flow.name)).collect(),
            MatterKind::Holes(holes) => holes.iter().map(|hole| format!("{place} hole {}", hole.package)).collect(),
        };
        Event { facts, project: matter.project.clone(), about: EventAbout::Matter(matter.clone()) }
    }
}

impl Outlook {
    pub fn new<'a>(projects: impl Iterator<Item = &'a Project> + Clone) -> Outlook {
        let mut matters: Vec<Matter> = projects.clone().flat_map(|project| project.matters.iter().cloned()).collect();
        matter::sort(&mut matters);
        let mut seen = HashSet::new();
        let needing = matters.iter().map(|matter| &matter.project).filter(|name| seen.insert(*name)).cloned().collect();
        let finished = projects.clone().flat_map(|project| {
            let runs = project.repositories.iter().flat_map(|place| place.runs.iter().map(move |run| (place, run)));
            runs.filter_map(move |(place, run)| Event::finished(project, &place.repository, run))
        });
        let places = projects.clone().flat_map(|project| &project.repositories);
        Outlook {
            needing,
            working: count(projects.clone(), |project| project.is_busy),
            unknown: count(projects.clone(), |project| !project.is_known),
            allowance: allowance(places.clone().flat_map(|place| &place.allowance)),
            events: finished.chain(matters.iter().map(Event::matter)).collect(),
            known: places.filter(|place| place.is_known).map(|place| place.repository.clone()).collect(),
            matters,
        }
    }
}

fn count<'a>(projects: impl Iterator<Item = &'a Project>, is_one: fn(&Project) -> bool) -> Whole {
    Whole(projects.filter(|project| is_one(project)).count() as i64)
}

fn allowance<'a>(all: impl Iterator<Item = &'a Allowance>) -> Vec<Allowance> {
    let mut latest: HashMap<&str, &Allowance> = HashMap::new();
    for window in all {
        let known = latest.entry(&window.name).or_insert(window);
        if window.seen.0 > known.seen.0 {
            *known = window;
        }
    }
    let mut windows: Vec<Allowance> = latest.into_values().cloned().collect();
    windows.sort_by(|one, other| {
        order(one.until.since(one.seen), other.until.since(other.seen)).then_with(|| one.name.cmp(&other.name))
    });
    windows
}

/// Those of which something was not told yet.
/// - `told`: Nil before anything was ever read. Then all is old, or the first look would tell everything.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn outlook_news(outlook: &Outlook, told: Option<Vec<String>>) -> Vec<Event> {
    let Some(told) = told else { return vec![] };
    let told: HashSet<String> = told.into_iter().collect();
    outlook.events.iter().filter(|event| !event.facts.iter().all(|fact| told.contains(fact))).cloned().collect()
}

/// What counts as told from now on. What is over can be told again when it comes back. Where nobody knows, it is kept.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn outlook_told(outlook: &Outlook, told: Option<Vec<String>>) -> Vec<String> {
    let known: HashSet<&str> = outlook.known.iter().map(String::as_str).collect();
    let is_open = |fact: &String| !known.contains(fact.split(' ').next().unwrap_or_default());
    let kept = told.unwrap_or_default().into_iter().filter(is_open);
    let mut facts: Vec<String> = kept.chain(outlook.events.iter().flat_map(|event| event.facts.clone())).collect();
    facts.sort();
    facts.dedup();
    facts
}
