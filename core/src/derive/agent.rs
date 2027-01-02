use super::order;
use crate::wire::projects::{Project, Pull, RepositoryAgent, RepositorySource, Run, Searched};

/// A run and where it works.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Work {
    /// `owner/name`, and the name alone.
    pub repository: String,
    pub name: String,
    pub run: Run,
}

/// The files of one repository that an agent got through.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SearchedIn {
    pub repository: String,
    pub files: Searched,
}

/// What one agent does in all repositories of a project.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Agent {
    pub name: String,
    pub source: RepositorySource,
    /// False for the place of GitHub Actions in a project where no agent mends what fails.
    pub is_set_up: bool,
    /// The newest first.
    pub work: Vec<Work>,
    pub pulls: Vec<Pull>,
    pub searched: Vec<SearchedIn>,
}

impl Agent {
    pub fn latest(&self) -> Option<&Work> {
        self.work.iter().find(|work| work.run.is_running()).or(self.work.first())
    }

    fn of(project: &Project, name: &str, source: RepositorySource) -> Agent {
        let places = &project.repositories;
        let mut work: Vec<Work> = places
            .iter()
            .flat_map(|place| place.runs.iter().filter(|run| run.r#loop == name).map(move |run| (place, run)))
            .map(|(place, run)| Work {
                repository: place.repository.clone(),
                name: place.name.clone(),
                run: run.clone(),
            })
            .collect();
        work.sort_by(|one, other| order(other.run.started.0, one.run.started.0));
        Agent {
            name: name.to_owned(),
            source,
            is_set_up: true,
            work,
            pulls: places.iter().flat_map(|place| &place.pulls).filter(|pull| pull.agent == name).cloned().collect(),
            searched: places
                .iter()
                .flat_map(|place| {
                    place.searched.iter().filter(|each| each.r#loop == name).map(move |each| (place, each))
                })
                .map(|(place, files)| SearchedIn { repository: place.name.clone(), files: files.clone() })
                .collect(),
        }
    }
}

/// In the order they were set up in, and DevOps wherever GitHub Actions run.
pub(crate) fn agents(project: &Project) -> Vec<Agent> {
    let places = &project.repositories;
    let ran = |name: &str| places.iter().any(|place| place.runs.iter().any(|run| run.r#loop == name));
    let mut order: Vec<(&str, RepositorySource)> = Vec::new();
    if places.iter().any(|place| place.takes_tasks) || ran(Run::REQUEST) {
        order.push((Run::REQUEST, RepositorySource::Other));
    }
    for RepositoryAgent { name, source, .. } in places.iter().flat_map(|place| &place.agents) {
        if order.iter().all(|(known, _)| known != name) {
            order.push((name, *source));
        }
    }
    if places.iter().any(|place| place.upgrades == Some(true)) || ran(Run::UPGRADE) {
        order.push((Run::UPGRADE, RepositorySource::Other));
    }
    let mut found: Vec<Agent> = order.into_iter().map(|(name, source)| Agent::of(project, name, source)).collect();
    let has_actions =
        |place: &crate::wire::projects::Repository| place.actions.workflows.as_ref().is_some_and(|all| !all.is_empty());
    if found.iter().all(|agent| agent.source != RepositorySource::Checks)
        && places.iter().any(|place| has_actions(place) || place.development.is_some())
    {
        let source = RepositorySource::Checks;
        found.push(Agent {
            name: "devops".into(),
            source,
            is_set_up: false,
            work: vec![],
            pulls: vec![],
            searched: vec![],
        });
    }
    found
}
