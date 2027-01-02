use serde::{Deserialize, Serialize};

use super::basic::{Time, Url, Whole};
use super::models::Staff;
use crate::derive::activity::Activity;
use crate::derive::agent::Agent;
use crate::derive::going::Going;
use crate::derive::hole::Hole;
use crate::derive::matter::Matter;

/// What a person calls one thing, in one repository or several. The first one stands for it.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Project {
    pub name: String,
    /// Nil where the service is too old to say.
    pub shelf: Option<ProjectShelf>,
    pub repositories: Vec<Repository>,
    /// What its repositories use of other projects. Nil where the service is too old to say.
    pub needs: Option<Vec<Need>>,
    /// In the order they were set up in, and DevOps wherever GitHub Actions run.
    #[serde(skip)]
    pub agents: Vec<Agent>,
    /// What goes on here, the agents first.
    #[serde(skip)]
    pub going: Vec<Going>,
    /// What waits for the owner, the most pressing first.
    #[serde(skip)]
    pub matters: Vec<Matter>,
    /// All of its repositories are.
    #[serde(skip)]
    pub is_known: bool,
    /// An agent or a workflow is at work.
    #[serde(skip)]
    pub is_busy: bool,
    /// Something went wrong the last time it ran.
    #[serde(skip)]
    pub is_failing: bool,
    /// The first of its repositories.
    #[serde(skip)]
    pub problem: String,
    /// GitHub Actions of all its repositories as one history.
    #[serde(skip)]
    pub actions: Actions,
    /// Commits by week in all its repositories together, this week last.
    #[serde(skip)]
    pub weeks: Vec<DevelopmentWeek>,
    /// What it is, in the words of the first repository that says so.
    #[serde(skip)]
    pub about: String,
}

/// Where its owner keeps it. GitHub is not asked about a hidden one.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum ProjectShelf {
    Main,
    Side,
    Hidden,
    #[default]
    #[serde(other)]
    Other,
}

/// Without `watched`, only what GitHub says of it is known.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Repository {
    pub repository: String,
    pub watched: bool,
    pub agents: Vec<RepositoryAgent>,
    /// Whether tasks can be set here from the app.
    pub takes_tasks: bool,
    /// Whether it merges by itself what has passed everything. Nil where the service is too old to say.
    pub merges: Option<bool>,
    /// Whether it goes on without a person, whatever a change touches.
    pub alone: Option<bool>,
    /// Whether updates of packages are merged by themselves once their checks pass.
    pub upgrades: Option<bool>,
    /// Tasks no run has taken up, the oldest first.
    pub tasks: Vec<QueuedTask>,
    /// The latest of each agent, newest first.
    pub runs: Vec<Run>,
    pub pulls: Vec<Pull>,
    pub searched: Vec<Searched>,
    pub allowance: Vec<Allowance>,
    /// Nil where no agent works, or the service is too old to say.
    pub models: Option<Staff>,
    pub actions: Actions,
    /// Nil until GitHub has answered once.
    pub development: Option<Development>,
    /// Why GitHub says nothing newer about that, or empty.
    pub unread: String,
    /// When GitHub answered last. Nil until it has told everything once.
    pub read: Option<Time>,
    pub problem: String,
    /// Without its owner.
    #[serde(skip)]
    pub name: String,
    /// GitHub has told everything, and lately. Otherwise nothing wrong does not mean that all is well.
    #[serde(skip)]
    pub is_known: bool,
    /// The latest run of each workflow, so that a failure long since put right says nothing any more.
    #[serde(skip)]
    pub latest_workflows: Vec<Workflow>,
    /// Workflows whose latest run went wrong, apart from those of pull requests.
    #[serde(skip)]
    pub failing: Vec<Workflow>,
    /// The worst first.
    #[serde(skip)]
    pub holes: Vec<Hole>,
    /// Pull requests that bring packages up to date.
    #[serde(skip)]
    pub updates: Vec<Change>,
    /// The others: work on the project itself.
    #[serde(skip)]
    pub changes: Vec<Change>,
    /// How many packages can be brought up to date.
    #[serde(skip)]
    pub outdated: Whole,
    /// Commits that no version has yet, zero where nobody knows.
    #[serde(skip)]
    pub unreleased: Whole,
}

/// A loop that is set up here, whether it ever ran or not.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RepositoryAgent {
    pub name: String,
    pub source: RepositorySource,
    /// What it looks for. Nil where the service is too old to say.
    pub subjects: Option<Vec<RepositorySubject>>,
}

/// One thing an agent looks for, and how far it has got with it.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RepositorySubject {
    pub id: String,
    pub title: String,
    pub focus: String,
    pub is_on: bool,
    /// The owner wrote it.
    pub is_own: bool,
    pub searched: Whole,
    pub total: Whole,
}

/// Where an agent finds its work: by reading the code, or from checks that fail on GitHub.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum RepositorySource {
    Code,
    Checks,
    #[default]
    #[serde(other)]
    Other,
}

/// What somebody asked for and waits for.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct QueuedTask {
    pub id: String,
    /// `task`, or the agent that is to run once.
    pub r#loop: String,
    pub text: String,
    pub by: String,
    pub created: Time,
}

/// How a repository comes along, as GitHub has it.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Development {
    /// What it is, or empty.
    pub about: String,
    pub homepage: String,
    pub language: String,
    pub private: bool,
    /// The newest first. Only of that one it is known what came after it.
    pub releases: Vec<DevelopmentRelease>,
    /// The oldest first, and this week last.
    pub weeks: Vec<DevelopmentWeek>,
    pub commits: Vec<DevelopmentCommit>,
    pub open: Vec<Change>,
    pub issues: Vec<DevelopmentIssue>,
    pub open_issues: Whole,
    pub closed_issues: Whole,
    pub milestones: Vec<DevelopmentMilestone>,
    pub alerts: Vec<DevelopmentAlert>,
    /// Whether GitHub looks for known holes here. Without that, no alert means nothing. Nil where it does not say.
    pub guarded: Option<bool>,
    pub parts: Vec<DevelopmentPart>,
    /// Changes no version has yet. Without versions, the latest ones.
    #[serde(skip)]
    pub news: Vec<DevelopmentCommit>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DevelopmentRelease {
    pub version: String,
    pub published: Time,
    pub url: Url,
    /// Commits that it does not have.
    pub since: Option<Whole>,
    /// What is new in it.
    pub notes: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DevelopmentWeek {
    pub start: Time,
    pub commits: Whole,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DevelopmentIssue {
    pub number: Whole,
    pub title: String,
    pub url: Url,
    pub updated: Time,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DevelopmentCommit {
    pub title: String,
    pub at: Time,
    pub url: Url,
    /// Only says that other commits came in.
    #[serde(skip)]
    pub is_merge: bool,
    /// Not one that only says that others came in, and not one that a release made about nothing but itself.
    #[serde(skip)]
    pub is_news: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DevelopmentMilestone {
    pub title: String,
    pub url: Url,
    pub due: Option<Time>,
    pub done: f64,
}

/// A package with a known hole.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DevelopmentAlert {
    pub package: String,
    pub severity: DevelopmentAlertSeverity,
    /// The first version without it, or empty.
    pub fixed: String,
    pub url: Url,
    /// Where it is published, such as `pip` or `npm`.
    pub ecosystem: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum DevelopmentAlertSeverity {
    Low,
    Moderate,
    High,
    Critical,
    #[default]
    #[serde(other)]
    Other,
}

/// One thing the repository is made of, such as its web page or its server.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DevelopmentPart {
    pub kind: DevelopmentPartKind,
    /// Where it lives. An empty one stands for the top of the repository.
    pub folders: Vec<String>,
    /// What it is made with, such as `Next.js 16`, or empty.
    pub tech: String,
    /// The latest commit that touched it.
    pub changed: Option<DevelopmentPartChanged>,
    /// Packages in it with a serious hole.
    pub holes: Whole,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum DevelopmentPartKind {
    Ios,
    Mac,
    Web,
    Server,
    Core,
    Infra,
    Docs,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DevelopmentPartChanged {
    pub title: String,
    pub at: Time,
}

/// An open pull request, whoever opened it.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Change {
    pub number: Whole,
    pub title: String,
    pub url: Url,
    pub author: String,
    pub draft: bool,
    pub updated: Time,
    pub checks: ChangeChecks,
    pub update: Option<ChangeUpdate>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum ChangeChecks {
    Passed,
    Failed,
    Running,
    None,
    #[default]
    #[serde(other)]
    Other,
}

/// Which package it brings up to date.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ChangeUpdate {
    pub package: String,
    pub old: String,
    pub new: String,
    /// More than one: `package` is the name of a group.
    pub count: Whole,
    /// Where it is published, such as `pip` or `npm`, or empty.
    pub ecosystem: String,
}

#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Pull {
    pub title: String,
    pub number: Whole,
    pub url: Url,
    /// A person has to decide about it at the terminal.
    pub decide: bool,
    pub reason: String,
    /// The agent that raised it.
    pub agent: String,
    /// `.other` where nobody knows.
    pub checks: ChangeChecks,
}

/// How many of the files a loop has to get through were read.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Searched {
    pub r#loop: String,
    pub searched: Whole,
    pub total: Whole,
}

/// One usage window of the subscription; shares from 0 to 1.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Allowance {
    pub name: String,
    pub used: f64,
    pub seen: Time,
    /// Above this, Touchstone starts nothing.
    pub limit: f64,
    /// After that, a word about it says nothing any more.
    #[serde(skip)]
    pub until: Time,
    /// Nothing new is started.
    #[serde(skip)]
    pub is_spent: bool,
}

/// One pass of a loop over a project.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Run {
    pub id: String,
    pub r#loop: String,
    /// What was asked for or found, or empty.
    pub title: String,
    pub started: Time,
    pub finished: Option<Time>,
    /// Nil while it goes on.
    pub outcome: Option<Outcome>,
    pub detail: String,
    pub fine: bool,
    /// The pull request it answers to.
    pub follows: Option<Whole>,
    pub pull: Option<Whole>,
    pub attempts: Whole,
    pub stages: Vec<Stage>,
    /// The tool the model took up last.
    pub tool: String,
    pub target: String,
    pub calls: Whole,
    /// What it does this moment.
    #[serde(skip)]
    pub activity: Activity,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum Outcome {
    Proposed,
    Waiting,
    Clean,
    Duplicate,
    Refuted,
    Failed,
    Full,
    Paused,
    Rehearsed,
    Stopped,
    Inconclusive,
    Blocked,
    Broken,
    Closed,
    Stale,
    Kept,
    Superseded,
    Forbidden,
    Error,
    Interrupted,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Stage {
    pub name: Step,
    pub state: StageState,
    /// Seconds such a step has usually taken lately.
    pub usual: Option<f64>,
    pub started: Option<Time>,
    pub seconds: Option<f64>,
    pub result: String,
    pub detail: String,
    pub model: Option<String>,
    pub tokens: Option<Whole>,
    /// How often it was begun in this run: more than once when something later sent the change back.
    pub rounds: Whole,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum StageState {
    Done,
    Running,
    Ahead,
    Failed,
    Skipped,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum Step {
    Observe,
    Scout,
    Repair,
    Reproduce,
    Verify,
    Review,
    Publish,
    Revisit,
    Update,
    Respond,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Actions {
    /// Nil until GitHub has answered once.
    pub workflows: Option<Vec<Workflow>>,
    /// The latest runs of all workflows that are over, newest first.
    pub past: Vec<Ended>,
    /// The files of its workflows. Nil until they have been read, which is not the same as none.
    pub flows: Option<Vec<CiFlow>>,
    pub problem: String,
}

/// What is wrong with a run, as far as its log says it.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiFault {
    pub kind: CiFaultKind,
    pub who: CiFaultWho,
    /// The line that says it, as a program wrote it.
    pub said: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CiFaultKind {
    Billing,
    /// No machine is there for it, or the one that had it went away.
    Runner,
    Approval,
    Secret,
    /// It may not do that in another repository.
    Foreign,
    /// A setting on GitHub forbids it.
    Setting,
    /// GitHub did not take what it pushed.
    Push,
    /// Something is not where it looks for it.
    File,
    Disk,
    Slow,
    Network,
    /// A service that it asks gives nothing.
    Upstream,
    Test,
    Check,
    #[default]
    #[serde(other)]
    Other,
}

/// What helps.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CiFaultWho {
    /// To run it once more.
    Again,
    Owner,
    #[default]
    #[serde(other)]
    Agent,
}

/// The file of a workflow as it is now.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiFlow {
    pub path: String,
    pub name: String,
    /// The events that start it, such as `push`.
    pub starts: Vec<String>,
    pub delivers: bool,
    pub to: Vec<CiGoal>,
    pub inputs: Vec<CiInput>,
}

/// Where a workflow brings something. Either is empty where its file does not say it.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiGoal {
    pub host: String,
    pub environment: String,
}

/// What a workflow asks of whoever starts it by hand.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiInput {
    pub name: String,
    pub about: String,
    /// `string`, `boolean`, `choice`, `number` or `environment`.
    pub kind: String,
    pub choices: Vec<String>,
    pub usual: String,
    pub is_needed: bool,
}

/// A workflow run that is over: enough of it to draw how it has gone lately.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Ended {
    pub id: Whole,
    pub state: WorkflowState,
    pub started: Time,
    pub seconds: f64,
}

/// One run of a GitHub Actions workflow.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Workflow {
    pub id: Whole,
    pub name: String,
    pub title: String,
    pub branch: String,
    pub url: Url,
    /// Of a pull request or another branch: it tells nothing of the project as it stands.
    pub proposed: bool,
    pub state: WorkflowState,
    pub started: Time,
    pub finished: Option<Time>,
    /// Steps. Those of jobs that wait for other jobs are not known yet.
    pub done: Whole,
    pub total: Whole,
    pub now: String,
    pub usual: Option<f64>,
    /// Whether it brings something to people. Nil until its file has been read.
    pub delivers: Option<bool>,
    /// What started it, such as `push` or `schedule`.
    pub event: String,
    pub commit: String,
    /// Its file. Empty for what GitHub does by itself.
    pub path: String,
    /// Why it failed or never began, the most pressing first.
    pub faults: Vec<CiFault>,
    /// What it does this moment.
    #[serde(skip)]
    pub activity: Activity,
    /// The step that runs. GitHub names one without a name after its action, with the commit it is pinned to.
    #[serde(skip)]
    pub step: String,
    /// Of its steps, which GitHub counts. Nil before it knows any.
    #[serde(skip)]
    pub share: Option<f64>,
    /// When it ends, if it takes as long as usual.
    #[serde(skip)]
    pub due: Option<Time>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum WorkflowState {
    Queued,
    Running,
    Passed,
    Failed,
    Cancelled,
    Unstarted,
    #[default]
    #[serde(other)]
    Other,
}

/// What one loop brought in a project over some days.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct LoopResult {
    pub project: String,
    pub repository: String,
    pub r#loop: String,
    pub runs: Whole,
    pub follow_ups: Whole,
    pub pulls: Whole,
    pub merged: Whole,
    pub declined: Whole,
    pub open: Whole,
    /// Nil while none was decided on.
    pub merge_rate: Option<f64>,
    pub tokens: Whole,
    pub tokens_per_merge: Option<Whole>,
}

/// A run among those of all projects.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ListedRun {
    pub project: String,
    pub repository: String,
    #[serde(flatten)]
    pub run: Run,
}

/// Everything the service says comes with its own clock, by which its times are read.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ProjectsAnswer {
    pub at: Time,
    pub projects: Vec<Project>,
    /// The names of all, where `projects` only has those that changed.
    pub order: Option<Vec<String>>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunsAnswer {
    pub at: Time,
    pub runs: Vec<ListedRun>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ResultsAnswer {
    pub at: Time,
    pub days: Whole,
    pub results: Vec<LoopResult>,
}

/// What one project uses of another one.
#[derive(Debug, Clone, Default, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Need {
    /// Who needs it.
    pub repository: String,
    /// The project that is needed, and its repository.
    pub on: String,
    pub to: String,
    pub kind: NeedKind,
    pub name: String,
    /// As it is asked for, or empty.
    pub version: String,
    /// The latest release, or empty.
    pub latest: String,
    /// That asks for it.
    pub file: String,
    /// It asks for less than there is. A range that the latest version falls into is not behind.
    #[serde(skip)]
    pub is_behind: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum NeedKind {
    Package,
    Image,
    Source,
    Ci,
    #[default]
    #[serde(other)]
    Other,
}

/// One job of a workflow run on GitHub.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiJob {
    pub id: Whole,
    pub name: String,
    pub state: CiJobState,
    pub url: Url,
    /// Nil where it never ran, or not yet.
    pub started: Option<Time>,
    pub finished: Option<Time>,
    pub done: Whole,
    pub total: Whole,
    /// The step that runs, or the one it failed at.
    pub step: String,
    pub machine: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CiJobState {
    /// Its turn has not come: others have to be done first.
    Planned,
    Waiting,
    Queued,
    Running,
    Passed,
    Failed,
    Cancelled,
    Skipped,
    Unstarted,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiJobs {
    /// Nil until GitHub has answered.
    pub jobs: Option<Vec<CiJob>>,
    /// What the file of the workflow plans. Empty where it cannot be read.
    pub stages: Vec<CiStage>,
    pub problem: String,
    pub at: Option<Time>,
    #[serde(skip)]
    pub graph: CiGraph,
}

/// One job of the workflow's file. A matrix is one, whatever it is made of.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiStage {
    pub key: String,
    pub name: String,
    pub needs: Vec<String>,
    /// How its jobs are called that are known before they are there.
    pub legs: Vec<String>,
    /// The jobs at GitHub that belong to it.
    pub jobs: Vec<Whole>,
    pub environment: String,
    pub usual: Option<f64>,
}

/// The stages in columns by what they wait for.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiGraph {
    pub nodes: Vec<CiNode>,
    /// Without those that others say already.
    pub lines: Vec<CiLine>,
    pub columns: Whole,
    /// How many places the tallest column takes.
    pub rows: f64,
    /// When all of it is done, if each takes as long as usual.
    pub due: Option<Time>,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiNode {
    pub key: String,
    pub name: String,
    pub state: CiJobState,
    pub column: Whole,
    /// From the top, in heights of a node. Not always a whole one, so that lines run straight.
    pub row: f64,
    pub jobs: Vec<CiJob>,
    /// The names of those that are still to come.
    pub legs: Vec<String>,
    pub environment: String,
    /// When it began, or is going to.
    pub started: Option<Time>,
    pub finished: Option<Time>,
    /// When it ends, if it takes as long as usual.
    pub due: Option<Time>,
    pub usual: Option<f64>,
    /// Of its jobs that are over and the steps of the others, where nobody knows the usual time.
    pub share: f64,
    /// It is among those that decide how long all of it takes.
    pub decides: bool,
}

/// From one node to another, by their places in the list.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiLine {
    pub from: Whole,
    pub to: Whole,
    pub decides: bool,
}

/// What one job does.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiStep {
    pub number: Whole,
    pub name: String,
    pub state: CiJobState,
    pub started: Option<Time>,
    pub finished: Option<Time>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiSteps {
    pub steps: Vec<CiStep>,
    /// What GitHub says of a job beside its log, such as why no machine took it.
    pub notes: Vec<String>,
}

/// Some lines of what a job wrote: the first of them is the line `first`, from 0, of `total`.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiLog {
    pub lines: Vec<CiLogLine>,
    pub first: Whole,
    pub total: Whole,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiLogLine {
    pub text: String,
    pub kind: CiLogKind,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CiLogKind {
    /// What GitHub itself calls an error, which ended the step.
    Error,
    Warning,
    Title,
    Command,
    /// What a program said is wrong.
    Wrong,
    #[default]
    #[serde(other)]
    Plain,
}

/// A session that was begun for a failure, a gap or an audit of the CI.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiHelper {
    pub at: Time,
    pub repository: String,
    pub task: CiTask,
    /// The run that failed, or 0.
    pub run: Whole,
    /// The workflow, the gap, or the title of a finding.
    pub about: String,
    pub machine: String,
    pub provider: String,
    /// Empty while it waits for its machine.
    pub session: String,
    /// It began by itself, because its owner lets failures be handled.
    pub is_automatic: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CiTask {
    Mend,
    Audit,
    SetUp,
    Finding,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiHelpers {
    pub at: Time,
    /// The latest first.
    pub helpers: Vec<CiHelper>,
}

/// What an audit found, each something that can be handed on by itself.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiFinding {
    pub title: String,
    pub detail: String,
    pub file: String,
    pub weight: CiWeight,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CiWeight {
    High,
    Low,
    #[default]
    #[serde(other)]
    Medium,
}

/// What an agent is asked to do about the CI, and who does it, as for any session.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiHelpAsked {
    pub task: CiTask,
    pub machine: String,
    /// The run to mend, and one job of it. 0: whichever failed first.
    pub run: Whole,
    pub job: Whole,
    /// `ci`, `build`, `staging` or `production`, for what is missing.
    pub gap: Option<String>,
    pub finding: Option<CiFinding>,
    /// Empty: what is usual on that machine.
    pub provider: String,
    pub mode: String,
    pub name: String,
    pub effort: String,
}

/// What can be deployed of a repository, where to, and how.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiOffer {
    pub ways: Vec<CiWay>,
    pub environments: Vec<CiEnvironment>,
    pub versions: Vec<CiVersion>,
    pub problem: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiWay {
    pub id: String,
    pub kind: CiWayKind,
    pub name: String,
    /// Where it can go. Empty: its file does not say it.
    pub environments: Vec<String>,
    /// Empty: it takes what is newest by itself.
    pub takes: Vec<CiVersionKind>,
    pub inputs: Vec<CiInput>,
    /// The machine it goes to, of the owner's.
    pub machine: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CiWayKind {
    Workflow,
    Compose,
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CiVersionKind {
    Tag,
    Branch,
    Commit,
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiEnvironment {
    pub name: String,
    /// Somebody has to say yes before a job goes on there.
    pub asks: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiVersion {
    #[serde(rename = "ref")]
    pub name: String,
    pub kind: CiVersionKind,
    pub commit: String,
    pub title: String,
    pub at: String,
}

/// What is in one version and not yet in another, the newest first.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiBetween {
    pub ahead: Whole,
    pub behind: Whole,
    pub commits: Vec<CiVersion>,
}

/// An environment that a run waits for a yes to.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiWaiting {
    pub name: String,
    /// Whether the owner is one of those who can say it.
    pub may: bool,
}

/// One deployment, as it is asked for.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CiDeploy {
    pub way: String,
    #[serde(rename = "ref")]
    pub version: String,
    pub environment: String,
    pub inputs: std::collections::HashMap<String, String>,
}
