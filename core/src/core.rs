use std::collections::{HashMap, HashSet};
use std::sync::{Mutex, MutexGuard, PoisonError};

use crate::derive::Settle;
use crate::derive::chain::{Around, Chain};
use crate::derive::graph::Graph;
use crate::derive::outlook::Outlook;
use crate::feed::{Feed, FeedAnswer};
use crate::http::{Reply, Request};
use crate::kept::{Answer, Keeper};
use crate::trouble::{Trouble, read};
use crate::wire::basic::Time;
use crate::wire::projects::{NeedKind, Project, ProjectShelf, ProjectsAnswer};

/// What came of asking.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct FeedNews {
    /// Nil where nothing has changed, so that nothing is drawn again.
    pub told: Option<FeedAnswer>,
    /// The moment it is of.
    pub at: Time,
    /// Seconds until it is time to ask again. Next to nothing where the service waits for what is new.
    pub pause: f64,
}

/// After so many parts the whole is asked for again, so that they do not pile up.
const PARTS: usize = 40;

#[derive(Debug, Default)]
struct Held {
    answer: Answer,
    is_new: bool,
}

#[derive(Debug, Default)]
struct State {
    held: HashMap<Feed, Held>,
    projects: Vec<Project>,
    around: Around,
}

impl State {
    /// Holds on to what a chain is made of.
    fn hold(&mut self, told: &FeedAnswer) {
        match told {
            FeedAnswer::Deployed(places) => self.around.places = Some(places.clone()),
            FeedAnswer::Releases(releases) => self.around.apps = Some(releases.apps.clone()),
            FeedAnswer::Runners(runners) => self.around.runners = Some(runners.clone()),
            _ => {}
        }
    }
}

/// Everything an app knows of one service, and how to ask it for more.
#[derive(Debug)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Object))]
pub struct Core {
    server: String,
    keeper: Option<Keeper>,
    state: Mutex<State>,
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
impl Core {
    /// Without a folder, nothing is kept on this device.
    #[cfg_attr(feature = "uniffi", uniffi::constructor)]
    pub fn new(server: String, folder: Option<String>) -> Self {
        Core { server, keeper: folder.as_deref().map(Keeper::new), state: Mutex::default() }
    }

    /// What this device still knows of it, to be shown until there is an answer.
    pub fn remembered(&self, feed: Feed) -> Option<FeedNews> {
        if self.state().held.contains_key(&feed) {
            return None;
        }
        let answer = self.keeper.as_ref()?.read(&self.name(&feed))?;
        let told = match feed {
            Feed::Projects => {
                let mut projects = Vec::new();
                for part in &answer.parts {
                    merge(&mut projects, read(part).ok()?).ok()?;
                }
                let mut state = self.state();
                state.projects = projects;
                told(&state.projects, |_| true)
            }
            _ => feed.told(answer.parts.last()?).ok()?.0,
        };
        let at = answer.at;
        let mut state = self.state();
        state.hold(&told);
        state.held.insert(feed, Held { answer, is_new: false });
        Some(FeedNews { told: Some(told), at, pause: 0.0 })
    }

    /// - `wait`: seconds the service may hold the answer back until it is another one than the asker has. What changes is then
    ///   here as soon as it did, and nothing is sent meanwhile. Without it, the answer comes at once.
    pub fn ask(&self, feed: Feed, wait: Option<u32>) -> Request {
        let request = Request::get(feed.path());
        let state = self.state();
        let Some(answer) = state.held.get(&feed).map(|held| &held.answer) else {
            return request;
        };
        let Some(tag) = answer.tag.clone().filter(|_| answer.parts.len() < PARTS) else {
            return request;
        };
        let mut request = request.with("If-None-Match", tag);
        if feed == Feed::Projects {
            request = request.with("Touchstone-Parts", "1".into());
        }
        if let Some(wait) = wait {
            request = request.waiting(wait);
        }
        request
    }

    /// Takes the answer to what was asked.
    pub fn take(&self, feed: Feed, reply: Reply, now: Time) -> Result<FeedNews, Trouble> {
        let pause = if reply.waited { 0.1 } else { feed.pause() };
        match reply.status {
            200 => {}
            304 => {
                let at = reply.at.as_deref().and_then(Time::read).unwrap_or(now);
                return Ok(FeedNews { told: None, at, pause });
            }
            _ => return Err(Trouble::of(&reply)),
        }
        let mut state = self.state();
        let (told, at, is_part) = if feed == Feed::Projects {
            let answer: ProjectsAnswer = read(&reply.body)?;
            let (at, is_part) = (answer.at, answer.order.is_some());
            let changed: HashSet<String> = answer.projects.iter().map(|project| project.name.clone()).collect();
            merge(&mut state.projects, answer)?;
            let told = told(&state.projects, |project| !is_part || changed.contains(&project.name));
            (told, Some(at), is_part)
        } else {
            let (told, at) = feed.told(&reply.body)?;
            (told, at, false)
        };
        let at = at.unwrap_or(now);
        state.hold(&told);
        let held = state.held.entry(feed).or_default();
        if !is_part {
            held.answer.parts.clear();
        }
        held.answer.parts.push(reply.body);
        (held.answer.tag, held.answer.at, held.is_new) = (reply.tag, at, true);
        Ok(FeedNews { told: Some(told), at, pause })
    }

    /// Writes down what is new, for the next start.
    pub fn keep(&self) {
        let Some(keeper) = &self.keeper else { return };
        let mut state = self.state();
        for (feed, held) in state.held.iter_mut().filter(|(feed, held)| held.is_new && feed.lasts()) {
            // It can be read anew at any time, so a full disk is no trouble.
            held.is_new = keeper.write(&self.name(feed), &held.answer).is_err();
        }
    }

    /// Deletes all that this device keeps of it.
    pub fn forget(&self) {
        *self.state() = State::default();
        if let Some(keeper) = &self.keeper {
            keeper.clear();
        }
    }

    /// Which of the projects that are shown use which.
    pub fn graph(&self, kinds: Vec<NeedKind>) -> Graph {
        let state = self.state();
        Graph::new(state.projects.iter().filter(is_shown), &kinds)
    }

    /// The way of a change to people in each project, as far as it is known by now.
    pub fn chains(&self) -> Vec<Chain> {
        let state = self.state();
        state.projects.iter().map(|project| Chain::new(project, &state.around)).collect()
    }
}

impl Core {
    fn state(&self) -> MutexGuard<'_, State> {
        // Whoever held it and failed has left it whole.
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn name(&self, feed: &Feed) -> String {
        format!("{} {}", self.server, feed.path())
    }
}

fn is_shown(project: &&Project) -> bool {
    project.shelf != Some(ProjectShelf::Hidden)
}

fn told(projects: &[Project], is_new: impl Fn(&Project) -> bool) -> FeedAnswer {
    FeedAnswer::Projects {
        changed: projects.iter().filter(|project| is_new(project)).cloned().collect(),
        order: projects.iter().map(|project| project.name.clone()).collect(),
        outlook: Outlook::new(projects.iter().filter(is_shown)),
    }
}

/// Puts what came where it belongs: all projects, or those that changed.
fn merge(projects: &mut Vec<Project>, mut answer: ProjectsAnswer) -> Result<(), Trouble> {
    answer.projects.iter_mut().for_each(Settle::settle);
    let Some(order) = answer.order else {
        *projects = answer.projects;
        return Ok(());
    };
    let known: HashSet<&str> = projects.iter().chain(&answer.projects).map(|project| project.name.as_str()).collect();
    if !order.iter().all(|name| known.contains(name.as_str())) {
        return Err(Trouble::Mismatch);
    }
    let earlier = std::mem::take(projects).into_iter().chain(answer.projects);
    let mut by_name: HashMap<String, Project> = earlier.map(|project| (project.name.clone(), project)).collect();
    *projects = order.iter().filter_map(|name| by_name.remove(name)).collect();
    Ok(())
}
