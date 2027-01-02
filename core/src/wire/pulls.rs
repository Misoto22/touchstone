use serde::{Deserialize, Serialize};

use super::basic::{Time, Url, Whole};
use super::projects::{ChangeChecks, CiJobState};
use super::sessions::MannerMode;

/// The pull request of a session, as much as a list shows of it.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct PullBrief {
    pub number: Whole,
    pub title: String,
    pub url: Url,
    pub state: PullState,
    pub checks: ChangeChecks,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum PullState {
    Open,
    Draft,
    Merged,
    Closed,
    #[default]
    #[serde(other)]
    Other,
}

/// What GitHub says of the branch that a session works on.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SessionPull {
    /// Empty: it works on no branch of a repository on GitHub.
    pub repository: String,
    pub branch: String,
    /// GitHub was asked and has answered. Until then it is what the lists know, or nothing.
    pub is_known: bool,
    pub problem: String,
    pub pull: Option<PullDetail>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct PullDetail {
    pub number: Whole,
    pub title: String,
    pub url: Url,
    pub state: PullState,
    pub checks: ChangeChecks,
    /// The branch that it goes into.
    pub base: String,
    /// The commit that all of this is said of.
    pub head: String,
    pub way: PullWay,
    /// How it would be merged: `squash`, `merge` or `rebase`.
    pub method: String,
    pub review: PullReview,
    /// Conversations about its lines that nobody has settled.
    pub unresolved: Whole,
    pub can_merge: bool,
    /// Something is wrong that an agent can mend.
    pub can_mend: bool,
    /// What somebody has to look at comes first. Nil until GitHub has said them.
    pub runs: Option<Vec<PullCheck>>,
}

/// Whether GitHub would merge it.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum PullWay {
    Ready,
    /// It would, although not every check has passed.
    Rough,
    Behind,
    Conflicts,
    Blocked,
    #[default]
    #[serde(other)]
    Unknown,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum PullReview {
    Approved,
    /// Somebody has to approve it first.
    Asked,
    Refused,
    #[default]
    #[serde(other)]
    None,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct PullCheck {
    pub name: String,
    /// The workflow that it belongs to, or empty.
    pub workflow: String,
    pub state: CiJobState,
    /// Nil: there is no page of it.
    pub url: Option<Url>,
    pub started: Option<Time>,
    pub finished: Option<Time>,
}

/// How freely the agent works on it.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct PullManner {
    pub mode: MannerMode,
    pub name: String,
    pub effort: String,
    pub chrome: bool,
}
