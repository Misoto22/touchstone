use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use super::basic::{Time, Whole};

/// How work is named, where it is put, what agents are told besides, and what is enforced.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Rules {
    pub single: String,
    pub several: String,
    pub worktree: String,
    pub branch: String,
    pub commit: String,
    pub pull: String,
    /// What a session is called. Empty where the service is too old to say.
    #[serde(default)]
    pub session: String,
    /// What kind of work a session may have been.
    #[serde(default)]
    pub kinds: Vec<RulesKind>,
    /// Whether sessions get such a name by themselves.
    #[serde(default)]
    pub named: bool,
    /// Whether one goes to the archive by itself once its pull request is merged.
    #[serde(default)]
    pub stowed: bool,
    pub types: Vec<String>,
    pub scope: RulesScope,
    pub longest: Whole,
    pub language: String,
    pub sections: Vec<String>,
    /// Told to every agent.
    pub more: String,
    pub roles: RulesRoles,
    pub checks: RulesChecks,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RulesKind {
    pub name: String,
    pub covers: String,
    /// Counts as the same, such as the word of another language.
    pub also: String,
    #[serde(default)]
    pub duty: RulesDuty,
}

/// The two sides of a project: how it is built, and what keeps it running.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum RulesDuty {
    #[default]
    Dev,
    Ops,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum RulesScope {
    Required,
    Optional,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RulesRoles {
    pub author: String,
    pub reviewer: String,
    pub scout: String,
    pub steward: String,
}

/// What a session is stopped from doing, whatever it was told.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RulesChecks {
    /// Names of branches, commits and pull requests.
    pub form: bool,
    /// No work on the default branch.
    pub main: bool,
    /// Nothing that loses work.
    pub lost: bool,
    pub secrets: bool,
    /// Paths that nobody changes.
    pub closed: Vec<String>,
    /// Has to pass before a session may end. Empty: nothing.
    pub before_end: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Conventions {
    /// As they were made, and as the owner has them for all projects.
    pub usual: Rules,
    pub common: Rules,
    /// Only of the projects that have their own.
    pub projects: HashMap<String, Rules>,
    pub strays: Vec<ConventionsStray>,
}

/// Something that is not as the rules want it.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ConventionsStray {
    pub project: String,
    pub kind: ConventionsStrayKind,
    pub why: ConventionsStrayWhy,
    pub machine: String,
    pub what: String,
    pub wanted: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum ConventionsStrayKind {
    Checkout,
    Commit,
    Pull,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum ConventionsStrayWhy {
    Place,
    Form,
    Length,
    #[default]
    #[serde(other)]
    Other,
}

/// Where the CI of each repository runs, and how many jobs the machines take at once.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Runners {
    pub at: Time,
    /// Where all of this is written down.
    pub repository: String,
    pub problem: String,
    pub is_known: bool,
    pub can_change: RunnersRights,
    pub repositories: Vec<RunnersPlace>,
    pub hosts: Vec<RunnersHost>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersRights {
    pub routes: bool,
    pub pools: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersOption {
    pub value: String,
    pub host: String,
}

/// A variable of a repository that names the runner of some of its jobs.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersRoute {
    pub name: String,
    pub value: Option<String>,
    /// As GitHub has it, which should be the same.
    pub live: Option<String>,
    pub is_known: bool,
    /// GitHub has it otherwise than it is written down.
    #[serde(skip)]
    pub differs: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersPlace {
    pub repository: String,
    pub is_monitored: bool,
    pub options: Vec<RunnersOption>,
    pub routes: Vec<RunnersRoute>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersPool {
    pub scope: String,
    /// Whose jobs it takes.
    pub target: String,
    /// Empty for the usual one of its scope.
    pub kind: String,
    pub label: String,
    pub is_on: bool,
    pub min: Option<Whole>,
    pub max: Option<Whole>,
    pub priority: Option<Whole>,
    /// Nil until GitHub has said so.
    pub online: Option<Whole>,
    pub busy: Option<Whole>,
    pub can_change: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersHost {
    pub host: String,
    pub kind: RunnersHostKind,
    /// How many jobs it takes at once, where that is set.
    pub slots: Option<Whole>,
    pub pools: Vec<RunnersPool>,
    /// Jobs that run there.
    #[serde(skip)]
    pub busy: Whole,
    /// Nil until GitHub has said it of any.
    #[serde(skip)]
    pub online: Option<Whole>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum RunnersHostKind {
    Linux,
    Mac,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersChange {
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub routes: Vec<RunnersChangeRoute>,
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub pools: Vec<RunnersChangePool>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersChangeRoute {
    pub repository: String,
    pub name: String,
    /// Nil takes the variable away.
    pub value: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RunnersChangePool {
    pub host: String,
    pub scope: String,
    pub field: RunnersChangePoolField,
    pub value: Whole,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum RunnersChangePoolField {
    Min,
    Max,
    Priority,
}
