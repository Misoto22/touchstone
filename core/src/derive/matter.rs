use super::hole::Hole;
use super::order;
use crate::wire::projects::{ChangeChecks, DevelopmentAlertSeverity, Project, Pull, Repository, Workflow};

/// Something that waits for the owner of the projects.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Matter {
    pub id: String,
    pub project: String,
    /// `owner/name`.
    pub repository: String,
    pub kind: MatterKind,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum MatterKind {
    /// Touchstone may not decide about it.
    Decide(Pull),
    /// Workflows whose latest run went wrong.
    Failing(Vec<Workflow>),
    Holes(Vec<Hole>),
    /// Touchstone is done with it, and only merging is left.
    Ready(Pull),
    /// Touchstone is done with it, and its checks fail.
    Stuck(Pull),
}

impl Matter {
    fn of(project: &str, place: &Repository, kind: MatterKind) -> Matter {
        let what = match &kind {
            MatterKind::Decide(pull) | MatterKind::Ready(pull) | MatterKind::Stuck(pull) => pull.number.to_string(),
            MatterKind::Failing(_) => "failing".to_owned(),
            MatterKind::Holes(_) => "holes".to_owned(),
        };
        let repository = place.repository.clone();
        Matter { id: format!("{repository} {what}"), project: project.to_owned(), repository, kind }
    }

    fn rank(&self) -> u8 {
        match self.kind {
            MatterKind::Decide(_) => 0,
            MatterKind::Failing(_) => 1,
            MatterKind::Stuck(_) => 2,
            MatterKind::Holes(_) => 3,
            MatterKind::Ready(_) => 4,
        }
    }

    /// Among those of one kind, the larger is the more pressing: the latest failure, and the most holes, critical ones first.
    fn weight(&self) -> f64 {
        match &self.kind {
            MatterKind::Failing(flows) => flows.first().map_or(0.0, |flow| flow.started.0),
            MatterKind::Holes(holes) => {
                let critical = holes.iter().filter(|hole| hole.severity == DevelopmentAlertSeverity::Critical).count();
                (critical * 1000 + holes.len()) as f64
            }
            MatterKind::Decide(_) | MatterKind::Ready(_) | MatterKind::Stuck(_) => 0.0,
        }
    }
}

/// The most pressing first.
pub(crate) fn sort(matters: &mut [Matter]) {
    matters.sort_by(|one, other| one.rank().cmp(&other.rank()).then_with(|| order(other.weight(), one.weight())));
}

pub(crate) fn matters(project: &Project) -> Vec<Matter> {
    let mut all = Vec::new();
    for place in &project.repositories {
        let mut add = |kind| all.push(Matter::of(&project.name, place, kind));
        for pull in &place.pulls {
            match pull.checks {
                _ if pull.decide => add(MatterKind::Decide(pull.clone())),
                ChangeChecks::Failed => add(MatterKind::Stuck(pull.clone())),
                // Soon it is one or the other.
                ChangeChecks::Running => {}
                _ => add(MatterKind::Ready(pull.clone())),
            }
        }
        if !place.failing.is_empty() {
            add(MatterKind::Failing(place.failing.clone()));
        }
        let holes: Vec<Hole> = place.holes.iter().filter(|hole| hole.is_pressing).cloned().collect();
        if !holes.is_empty() {
            add(MatterKind::Holes(holes));
        }
    }
    sort(&mut all);
    all
}
