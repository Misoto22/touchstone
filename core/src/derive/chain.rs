//! The way of a change from a commit to the people who use it, and how well each link of it is.
use std::collections::HashSet;

use super::order;
use super::store_app::{StoreAppStanding, StoreAppStation, StoreAppStop};
use crate::wire::basic::{Time, Whole};
use crate::wire::conventions::{Runners, RunnersPlace};
use crate::wire::outside::{Deployed, DeployedHealth, DeployedState, StoreApp};
use crate::wire::projects::{CiFault, CiFaultKind, CiFlow, Project, Repository, Workflow, WorkflowState};

/// A run is called slow from so many times its usual length on.
const SLOWER: f64 = 1.5;
/// Of a goal, what keeps something for others and does not run it.
const SHELVES: [&str; 5] = ["registry", "pypi", "npm", "crates", "github"];

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Chain {
    pub project: String,
    /// In the order in which a change passes them. One that has no meaning here is not among them.
    pub links: Vec<ChainLink>,
    /// Of all of it.
    pub state: ChainState,
    /// The place of the first that is broken.
    pub broken: Option<Whole>,
    /// Where it runs, by whom it is for. What people use comes last, and is always there.
    pub lanes: Vec<ChainLane>,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ChainLink {
    pub kind: ChainKind,
    pub state: ChainState,
    pub why: ChainWhy,
    /// Who or what it is about: a host, a workflow, or what a program said.
    pub said: String,
    pub fault: Option<CiFault>,
    pub since: Option<Time>,
    /// How much is done of what goes on.
    pub share: Option<f64>,
    /// Where more is told: a run of this repository, a place, or an app by its bundle.
    pub repository: String,
    pub run: Option<Whole>,
    pub place: Option<Deployed>,
    pub bundle: String,
    /// Something before it is broken, so that it says little now.
    pub is_behind: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum ChainKind {
    Code,
    Ci,
    Runner,
    Build,
    Delivery,
    Environment,
    Address,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum ChainState {
    Well,
    Moving,
    Slow,
    Broken,
    Unknown,
    Absent,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum ChainWhy {
    Fine,
    NotRead,
    NotSetUp,
    /// It never ran, or nothing of it is known any more.
    NeverRan,
    Unreadable,
    Failed,
    Running,
    /// It took much longer than usual.
    Slower,
    /// What is needed before it did not come.
    NotBegun,
    NoMachine,
    /// All of its machines are busy.
    NoRoom,
    /// A host takes each push by itself.
    ByHost,
    ByHand,
    Deploying,
    DeployFailed,
    Stopped,
    Unhealthy,
    Down,
    SlowAnswer,
    Unchecked,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ChainLane {
    pub aim: ChainAim,
    pub places: Vec<ChainPlace>,
    pub apps: Vec<ChainApp>,
    /// Commits that are in the lane before it and not yet in this one. Nil where nobody can say.
    pub waiting: Option<Whole>,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ChainPlace {
    pub place: Deployed,
    /// Commits of the default branch that it does not have. Nil where its commit is not among the latest.
    pub behind: Option<Whole>,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ChainApp {
    pub bundle: String,
    pub name: String,
    pub stop: StoreAppStop,
}

/// Whom an environment is for.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum ChainAim {
    Preview,
    Staging,
    Production,
}

/// What other feeds say of all projects. Nil: not read yet.
#[derive(Debug, Default)]
pub(crate) struct Around {
    pub places: Option<Vec<Deployed>>,
    pub apps: Option<Vec<StoreApp>>,
    pub runners: Option<Runners>,
}

impl ChainLink {
    fn new(kind: ChainKind, state: ChainState, why: ChainWhy) -> Self {
        ChainLink {
            kind,
            state,
            why,
            said: String::new(),
            fault: None,
            since: None,
            share: None,
            repository: String::new(),
            run: None,
            place: None,
            bundle: String::new(),
            is_behind: false,
        }
    }

    fn says(self, said: &str) -> Self {
        ChainLink { said: said.to_owned(), ..self }
    }

    fn at(self, place: &Deployed) -> Self {
        ChainLink { since: Some(place.at), repository: place.repository.clone(), place: Some(place.clone()), ..self }
    }
}

/// A run with the repository it belongs to.
type Ran<'a> = (&'a Repository, &'a Workflow);

impl Chain {
    pub(crate) fn new(project: &Project, around: &Around) -> Chain {
        let lanes = lanes(project, around);
        let runs = runs(project);
        let (shipping, checking): (Vec<Ran>, Vec<Ran>) =
            runs.into_iter().partition(|(_, run)| run.delivers == Some(true));
        let (shelving, shipping): (Vec<Ran>, Vec<Ran>) =
            shipping.into_iter().partition(|(place, run)| only_shelves(place, run));
        let ci = ci(project, &checking);
        let all = [&checking[..], &shelving, &shipping].concat();
        let mut links = vec![code(project)];
        links.push(ci.clone());
        if ci.state != ChainState::Absent {
            links.push(runner(project, &all, around.runners.as_ref(), &ci));
        }
        links.extend(ran(ChainKind::Build, &shelving));
        links.push(delivery(project, &shipping, &shelving, &lanes, around));
        links.push(environment(&lanes, around));
        links.extend(address(&lanes));
        let broken = links.iter().position(|link| link.state == ChainState::Broken);
        if let Some(first) = broken {
            links.iter_mut().skip(first + 1).for_each(|link| link.is_behind = true);
        }
        let has = |state| links.iter().any(|link| link.state == state);
        let order = [ChainState::Broken, ChainState::Moving, ChainState::Slow, ChainState::Unknown, ChainState::Absent];
        Chain {
            project: project.name.clone(),
            state: order.into_iter().find(|&state| has(state)).unwrap_or(ChainState::Well),
            broken: broken.map(|first| Whole(first as i64)),
            links,
            lanes,
        }
    }
}

/// The latest of each workflow that says something of the project as it stands. Those that only run on a clock come in only
/// where there is nothing else.
fn runs(project: &Project) -> Vec<Ran<'_>> {
    let all = project.repositories.iter().flat_map(|place| {
        place.latest_workflows.iter().filter(|run| !run.proposed && run.event != "dynamic").map(move |run| (place, run))
    });
    let (clocked, pushed): (Vec<Ran>, Vec<Ran>) = all.partition(|(_, run)| run.event == "schedule");
    if pushed.is_empty() { clocked } else { pushed }
}

fn flow<'a>(place: &'a Repository, run: &Workflow) -> Option<&'a CiFlow> {
    place.actions.flows.as_ref()?.iter().find(|flow| flow.path == run.path)
}

/// What it makes is kept somewhere, and runs nowhere because of it.
fn only_shelves(place: &Repository, run: &Workflow) -> bool {
    flow(place, run).is_some_and(|flow| {
        !flow.to.is_empty()
            && flow.to.iter().all(|goal| SHELVES.contains(&goal.host.as_str()) && goal.environment.is_empty())
    })
}

fn code(project: &Project) -> ChainLink {
    use {ChainKind::Code, ChainState::*};
    let troubled = project.repositories.iter().find(|place| !place.problem.is_empty() || !place.unread.is_empty());
    let last = project.repositories.iter().filter_map(|place| place.development.as_ref()?.commits.first());
    let last = last.max_by(|one, other| order(one.at.0, other.at.0));
    let link = match troubled {
        Some(place) => {
            let said = if place.problem.is_empty() { &place.unread } else { &place.problem };
            ChainLink {
                repository: place.repository.clone(),
                ..ChainLink::new(Code, Broken, ChainWhy::Unreadable).says(said)
            }
        }
        None if project.repositories.iter().any(|place| place.development.is_none()) => {
            ChainLink::new(Code, Unknown, ChainWhy::NotRead)
        }
        None => ChainLink::new(Code, Well, ChainWhy::Fine).says(last.map_or("", |commit| &commit.title)),
    };
    ChainLink { since: last.map(|commit| commit.at), ..link }
}

/// How the latest runs of some workflows went, by the one that says most.
fn ran(kind: ChainKind, runs: &[Ran]) -> Option<ChainLink> {
    use ChainState::*;
    let newest = |found: &dyn Fn(&Workflow) -> bool| {
        runs.iter().filter(|(_, run)| found(run)).max_by(|one, other| order(one.1.started.0, other.1.started.0))
    };
    let took = |run: &Workflow| run.finished.map(|end| end.0 - run.started.0).unwrap_or_default();
    let is_slow = |run: &Workflow| {
        run.state == WorkflowState::Passed && run.usual.is_some_and(|usual| took(run) > usual * SLOWER)
    };
    let (state, why, (place, run)) = None
        .or_else(|| newest(&|run| run.state == WorkflowState::Failed).map(|it| (Broken, ChainWhy::Failed, it)))
        .or_else(|| newest(&|run| run.state == WorkflowState::Unstarted).map(|it| (Unknown, ChainWhy::NotBegun, it)))
        .or_else(|| newest(&Workflow::is_going).map(|it| (Moving, ChainWhy::Running, it)))
        .or_else(|| newest(&is_slow).map(|it| (Slow, ChainWhy::Slower, it)))
        .or_else(|| newest(&|_| true).map(|it| (Well, ChainWhy::Fine, it)))?;
    let fault = (state == Broken).then(|| run.faults.first().cloned()).flatten();
    Some(ChainLink {
        fault,
        since: Some(run.finished.unwrap_or(run.started)),
        share: run.share.filter(|_| state == Moving),
        repository: place.repository.clone(),
        run: Some(run.id),
        ..ChainLink::new(kind, state, why).says(&run.name)
    })
}

fn ci(project: &Project, runs: &[Ran]) -> ChainLink {
    use {ChainKind::Ci, ChainState::*};
    if let Some(mut link) = ran(Ci, runs) {
        // Then it is its machine that is at fault, which is the next link.
        if link.fault.as_ref().is_some_and(is_of_machine) {
            (link.state, link.why, link.fault) = (Unknown, ChainWhy::NotBegun, None);
        }
        return link;
    }
    let actions = || project.repositories.iter().map(|place| &place.actions);
    if actions().any(|actions| actions.workflows.is_none() || actions.flows.is_none()) {
        return ChainLink::new(Ci, Unknown, ChainWhy::NotRead);
    }
    // One that only runs for pull requests is a CI as well.
    let checks = actions().flat_map(|actions| actions.flows.iter().flatten()).find(|flow| !flow.delivers);
    match checks {
        Some(flow) => ChainLink::new(Ci, Well, ChainWhy::NeverRan).says(&flow.name),
        None => ChainLink::new(Ci, Absent, ChainWhy::NotSetUp),
    }
}

fn is_of_machine(fault: &CiFault) -> bool {
    matches!(fault.kind, CiFaultKind::Billing | CiFaultKind::Runner)
}

/// What the jobs run on: machines of its owner that are there and have room, or those of GitHub.
fn runner(project: &Project, runs: &[Ran], runners: Option<&Runners>, ci: &ChainLink) -> ChainLink {
    use {ChainKind::Runner, ChainState::*};
    let refused = runs.iter().find(|(_, run)| {
        run.state == WorkflowState::Unstarted
            || (run.state == WorkflowState::Failed && run.faults.first().is_some_and(is_of_machine))
    });
    if let Some((place, run)) = refused {
        return ChainLink {
            fault: run.faults.first().cloned(),
            since: Some(run.finished.unwrap_or(run.started)),
            repository: place.repository.clone(),
            run: Some(run.id),
            ..ChainLink::new(Runner, Broken, ChainWhy::NoMachine).says(&run.name)
        };
    }
    let names: HashSet<String> = project.repositories.iter().map(|place| place.name.to_lowercase()).collect();
    let is_ours =
        |place: &&RunnersPlace| names.contains(&place.repository.rsplit('/').next().unwrap_or_default().to_lowercase());
    let Some(runners) = runners else {
        return ChainLink::new(Runner, if ci.state == Unknown { Unknown } else { Well }, ChainWhy::Fine);
    };
    let used: HashSet<&str> = runners
        .repositories
        .iter()
        .filter(is_ours)
        .flat_map(|place| {
            place
                .routes
                .iter()
                .filter_map(|route| place.options.iter().find(|one| Some(&one.value) == route.value.as_ref()))
        })
        .map(|option| option.host.as_str())
        .collect();
    let hosts: Vec<_> = runners.hosts.iter().filter(|host| used.contains(host.host.as_str())).collect();
    let (why, state, host) = if let Some(away) = hosts.iter().find(|host| host.online == Some(Whole(0))) {
        (ChainWhy::NoMachine, Broken, Some(away))
    } else if let Some(full) =
        hosts.iter().find(|host| host.slots.is_some_and(|slots| slots.0 > 0 && host.busy.0 >= slots.0))
    {
        (ChainWhy::NoRoom, Slow, Some(full))
    } else {
        (ChainWhy::Fine, Well, hosts.first())
    };
    ChainLink::new(Runner, state, why).says(host.map_or("", |host| &host.host))
}

/// Who brings it out, and how the last time went.
fn delivery(project: &Project, runs: &[Ran], shelving: &[Ran], lanes: &[ChainLane], around: &Around) -> ChainLink {
    use {ChainKind::Delivery, ChainState::*};
    let places = || lanes.iter().flat_map(|lane| &lane.places).map(|each| &each.place);
    let latest = places().filter(|place| !place.host.is_empty()).max_by(|one, other| order(one.at.0, other.at.0));
    if let Some(link) = ran(Delivery, runs) {
        return link;
    }
    if let Some(place) =
        latest.filter(|place| ["vercel", "cloudflare", "netlify", "github"].contains(&place.host.as_str()))
    {
        let (state, why) = match place.state {
            DeployedState::Failed => (Broken, ChainWhy::DeployFailed),
            DeployedState::Deploying => (Moving, ChainWhy::Deploying),
            _ => (Well, ChainWhy::ByHost),
        };
        return ChainLink::new(Delivery, state, why).says(&place.host).at(place);
    }
    if let Some(app) = lanes.iter().flat_map(|lane| &lane.apps).next() {
        return ChainLink {
            bundle: app.bundle.clone(),
            since: app.stop.at,
            ..ChainLink::new(Delivery, Well, ChainWhy::ByHand).says(&app.name)
        };
    }
    if let Some(place) = places().max_by(|one, other| order(one.at.0, other.at.0)) {
        return ChainLink::new(Delivery, Well, ChainWhy::ByHand).at(place);
    }
    let is_read = around.places.is_some() && project.repositories.iter().all(|place| place.actions.flows.is_some());
    if !is_read {
        return ChainLink::new(Delivery, Unknown, ChainWhy::NotRead);
    }
    let flows = project.repositories.iter().flat_map(|place| place.actions.flows.iter().flatten());
    match flows.into_iter().find(|flow| flow.delivers) {
        // A library goes to its shelf, and there it is where it has to be.
        Some(flow) if !shelving.is_empty() => ChainLink::new(Delivery, Well, ChainWhy::Fine).says(&flow.name),
        Some(flow) => ChainLink::new(Delivery, Unknown, ChainWhy::NeverRan).says(&flow.name),
        None => ChainLink::new(Delivery, Absent, ChainWhy::NotSetUp),
    }
}

fn environment(lanes: &[ChainLane], around: &Around) -> ChainLink {
    use {ChainKind::Environment, ChainState::*};
    let looked = |place: &Deployed| {
        let is_ill = place.services.iter().any(|each| !each.is_running || each.health == "unhealthy");
        match place.state {
            DeployedState::Stopped => (Broken, ChainWhy::Stopped),
            _ if !place.services.is_empty() && is_ill => (Broken, ChainWhy::Unhealthy),
            DeployedState::Deploying => (Moving, ChainWhy::Deploying),
            // What ran before still runs.
            DeployedState::Failed => (Slow, ChainWhy::DeployFailed),
            _ => (Well, ChainWhy::Fine),
        }
    };
    let production = lanes.iter().filter(|lane| lane.aim == ChainAim::Production);
    let all: Vec<&Deployed> = production.clone().flat_map(|lane| &lane.places).map(|each| &each.place).collect();
    if let Some((place, (state, why))) =
        all.iter().map(|place| (place, looked(place))).min_by_key(|(_, (state, _))| rank(*state))
    {
        return ChainLink::new(Environment, state, why)
            .says(if place.version.is_empty() { short(&place.commit) } else { &place.version })
            .at(place);
    }
    if let Some(app) = production.flat_map(|lane| &lane.apps).next() {
        let (state, why) = match app.stop.standing {
            StoreAppStanding::Failed => (Broken, ChainWhy::DeployFailed),
            StoreAppStanding::Going => (Moving, ChainWhy::Deploying),
            _ => (Well, ChainWhy::Fine),
        };
        return ChainLink {
            bundle: app.bundle.clone(),
            since: app.stop.at,
            ..ChainLink::new(Environment, state, why).says(&app.stop.version)
        };
    }
    if around.places.is_none() || around.apps.is_none() {
        return ChainLink::new(Environment, Unknown, ChainWhy::NotRead);
    }
    ChainLink::new(Environment, Absent, ChainWhy::NotSetUp)
}

/// Whether what people open answers. Nothing where there is nothing to open.
fn address(lanes: &[ChainLane]) -> Option<ChainLink> {
    use {ChainKind::Address, ChainState::*};
    let looked = |place: &Deployed| match place.health {
        DeployedHealth::Down => (Broken, ChainWhy::Down),
        DeployedHealth::Slow => (Slow, ChainWhy::SlowAnswer),
        DeployedHealth::Up => (Well, ChainWhy::Fine),
        _ => (Unknown, ChainWhy::Unchecked),
    };
    let production = lanes.iter().filter(|lane| lane.aim == ChainAim::Production).flat_map(|lane| &lane.places);
    let open = production.map(|each| &each.place).filter(|place| !place.url.is_empty());
    let (place, (state, why)) = open.map(|place| (place, looked(place))).min_by_key(|(_, (state, _))| rank(*state))?;
    // One that wants a login first cannot be looked at, and that is no fault.
    let state = if state == Unknown { Well } else { state };
    let host = place.url.split("://").last().and_then(|rest| rest.split('/').next()).unwrap_or_default();
    Some(ChainLink { since: place.asked, ..ChainLink::new(Address, state, why).says(host).at(place) })
}

fn rank(state: ChainState) -> u8 {
    match state {
        ChainState::Broken => 0,
        ChainState::Moving => 1,
        ChainState::Slow => 2,
        ChainState::Unknown => 3,
        ChainState::Well => 4,
        ChainState::Absent => 5,
    }
}

fn short(commit: &str) -> &str {
    commit.get(..7).unwrap_or(commit)
}

impl ChainAim {
    /// Nil where its name does not tell.
    pub fn of(environment: &str) -> Option<ChainAim> {
        let name = environment.to_lowercase();
        let words: HashSet<&str> = name.split(|letter: char| !letter.is_alphabetic()).collect();
        let has = |all: &[&str]| all.iter().any(|word| words.contains(word));
        if has(&["preview", "pr", "dev", "development"]) {
            Some(ChainAim::Preview)
        } else if has(&["staging", "stage", "beta", "testflight", "test", "testing", "uat", "qa", "canary"]) {
            Some(ChainAim::Staging)
        } else if has(&["production", "prod", "live", "pages", "pypi", "npm", "release"]) {
            Some(ChainAim::Production)
        } else {
            None
        }
    }
}

fn lanes(project: &Project, around: &Around) -> Vec<ChainLane> {
    let own = || around.places.iter().flatten().filter(|place| place.project == project.name);
    // Where nothing is called production, what runs without such a name is what people use.
    let is_named = own().any(|place| ChainAim::of(&place.environment) == Some(ChainAim::Production));
    let aim = |place: &Deployed| {
        ChainAim::of(&place.environment).unwrap_or(if is_named { ChainAim::Staging } else { ChainAim::Production })
    };
    let apps: Vec<&StoreApp> = around.apps.iter().flatten().filter(|app| app.project == project.name).collect();
    let mut lanes = Vec::new();
    for lane in [ChainAim::Preview, ChainAim::Staging, ChainAim::Production] {
        let mut places: Vec<ChainPlace> = own()
            .filter(|&place| aim(place) == lane)
            .map(|place| ChainPlace { place: place.clone(), behind: behind(project, place) })
            .collect();
        places.sort_by(|one, other| order(other.place.at.0, one.place.at.0));
        let apps: Vec<ChainApp> = apps.iter().filter_map(|app| in_lane(app, lane)).collect();
        // A preview is nothing that is missed, but without a production nothing of this is of use to anybody.
        if lane == ChainAim::Preview && places.is_empty() {
            continue;
        }
        lanes.push(ChainLane { aim: lane, places, apps, waiting: None });
    }
    let least = |lane: &ChainLane| lane.places.iter().filter_map(|each| each.behind).map(|count| count.0).min();
    for index in 0..lanes.len() {
        // An environment that nobody has brought anything to says nothing of the next one.
        let before =
            lanes[..index].iter().rev().filter(|lane| lane.aim == ChainAim::Staging).find_map(least).unwrap_or(0);
        lanes[index].waiting = least(&lanes[index]).map(|own| Whole((own - before).max(0)));
    }
    lanes
}

fn in_lane(app: &StoreApp, lane: ChainAim) -> Option<ChainApp> {
    let stations: &[StoreAppStation] = match lane {
        ChainAim::Preview => &[],
        ChainAim::Staging => &[StoreAppStation::Testers, StoreAppStation::Team],
        ChainAim::Production => &[StoreAppStation::Store, StoreAppStation::Review],
    };
    let stop = stations.iter().find_map(|station| {
        app.way.iter().find(|stop| stop.station == *station && stop.standing != StoreAppStanding::None)
    })?;
    Some(ChainApp { bundle: app.bundle.clone(), name: app.name.clone(), stop: stop.clone() })
}

/// How many of the latest commits came after the one that runs there.
fn behind(project: &Project, place: &Deployed) -> Option<Whole> {
    if place.commit.len() < 7 {
        return None;
    }
    let known = project.repositories.iter().find(|each| each.repository == place.repository)?.development.as_ref()?;
    let is_it = |url: &str| {
        url.rsplit('/').next().is_some_and(|sha| sha.starts_with(&place.commit) || place.commit.starts_with(sha))
    };
    known.commits.iter().position(|commit| is_it(&commit.url.0)).map(|index| Whole(index as i64))
}
