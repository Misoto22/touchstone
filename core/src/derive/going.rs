use std::collections::BTreeMap;

use super::activity::Activity;
use super::order;
use crate::wire::basic::Time;
use crate::wire::control::Job;
use crate::wire::projects::{Project, Run, Workflow, WorkflowState};

/// Anything that goes on, whoever does it: an agent, GitHub Actions or a machine.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Going {
    pub id: String,
    /// Of the project, or of the machine.
    pub place: String,
    pub repositories: Vec<String>,
    pub source: GoingSource,
    pub activity: Activity,
    pub started: Time,
    /// From 0 to 1. Nil where nobody knows, and for a run, whose clock says it.
    pub share: Option<f64>,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum GoingSource {
    Run(Run),
    /// Workflows that were started by the same change.
    Workflows(Vec<Workflow>),
    Job(Job),
}

impl Going {
    pub(crate) fn run(run: &Run, place: &str, repositories: &[String]) -> Going {
        Going {
            id: run.id.clone(),
            place: place.to_owned(),
            repositories: repositories.to_vec(),
            activity: run.activity,
            started: run.started,
            share: None,
            source: GoingSource::Run(run.clone()),
        }
    }

    pub(crate) fn job(job: &Job, place: String) -> Going {
        Going {
            id: job.id.clone(),
            place,
            repositories: vec![],
            activity: job.activity,
            started: job.started,
            share: job.share,
            source: GoingSource::Job(job.clone()),
        }
    }

    fn workflows(id: String, place: &str, repositories: &[String], mut flows: Vec<Workflow>) -> Going {
        flows.sort_by(|one, other| one.name.cmp(&other.name));
        let activity = if flows.iter().any(|flow| flow.activity == Activity::Deploying) {
            Activity::Deploying
        } else {
            let runs = flows.iter().find(|flow| flow.state == WorkflowState::Running);
            runs.or(flows.first()).map_or(Activity::Checking, |flow| flow.activity)
        };
        let started =
            flows.iter().map(|flow| flow.started).min_by(|one, other| order(one.0, other.0)).unwrap_or_default();
        let sum = |of: fn(&Workflow) -> i64| flows.iter().map(of).sum::<i64>();
        let (done, total) = (sum(|flow| flow.done.0), sum(|flow| flow.total.0));
        let share = (total > 0).then(|| done as f64 / total as f64);
        let source = GoingSource::Workflows(flows);
        Going { id, place: place.to_owned(), repositories: repositories.to_vec(), activity, started, share, source }
    }
}

/// The agents first.
pub(crate) fn going(project: &Project) -> Vec<Going> {
    let names: Vec<String> = project.repositories.iter().map(|place| place.repository.clone()).collect();
    let work = project.agents.iter().flat_map(|agent| &agent.work).filter(|work| work.run.is_running());
    let mut all: Vec<Going> = work.map(|work| Going::run(&work.run, &project.name, &names)).collect();
    let mut flows: Vec<Going> = Vec::new();
    for place in &project.repositories {
        let mut same: BTreeMap<String, Vec<Workflow>> = BTreeMap::new();
        for flow in place.actions.workflows.iter().flatten().filter(|flow| flow.is_going()) {
            same.entry(format!("{} {} {}", place.repository, flow.branch, flow.title)).or_default().push(flow.clone());
        }
        flows.extend(same.into_iter().map(|(id, flows)| Going::workflows(id, &project.name, &names, flows)));
    }
    flows.sort_by(|one, other| order(other.started.0, one.started.0));
    all.extend(flows);
    all
}
