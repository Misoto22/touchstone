use serde::{Deserialize, Serialize};

use super::basic::{Time, Whole};
use super::sessions::Opening;

/// Prompts that begin a session by themselves.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Automations {
    pub at: Time,
    /// The time zone of the computer that looks at the clock.
    pub zone: String,
    pub automations: Vec<Automation>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Automation {
    pub id: String,
    pub name: String,
    pub is_on: bool,
    pub when: AutomationWhen,
    /// Nil where it is off.
    pub next: Option<Time>,
    pub machine: String,
    pub wish: Opening,
    /// A command that has to succeed first. Empty: always.
    pub condition: String,
    /// The latest first.
    pub runs: Vec<AutomationRun>,
}

/// By the clock of the computer.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct AutomationWhen {
    pub kind: AutomationWhenKind,
    pub hour: Whole,
    pub minute: Whole,
    /// Monday is 1 and Sunday 7.
    pub day: Whole,
    /// Five parts, where it is that kind.
    pub cron: String,
    /// For failures: how many of them are handled in a day at most.
    pub most: Whole,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum AutomationWhenKind {
    Hourly,
    Daily,
    Weekdays,
    Weekly,
    Cron,
    /// Whenever a run on the default branch or a deployment of the project fails.
    Failure,
}

/// One time that it was due, or that its owner tapped.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct AutomationRun {
    pub id: Whole,
    pub at: Time,
    /// Nil where its owner tapped.
    pub due: Option<Time>,
    pub state: AutomationRunState,
    pub machine: String,
    pub provider: String,
    /// Empty until it has begun.
    pub session: String,
    pub problem: String,
    /// How often in a row it ended like this.
    pub times: Whole,
    /// The run on GitHub that failed, where that began it, and its workflow.
    pub cause: Whole,
    pub workflow: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum AutomationRunState {
    /// It is asked whether there is something to do.
    Checking,
    Handing,
    /// For its machine.
    Waiting,
    Begun,
    /// There was nothing to do.
    Nothing,
    /// The session before still worked.
    Skipped,
    /// The computer was off for too long.
    Missed,
    Failed,
    /// Nobody knows whether it arrived.
    Unsure,
    Withdrawn,
    #[default]
    #[serde(other)]
    Other,
}

/// An automation as its owner writes it.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct AutomationPlan {
    /// Empty: after its first words.
    pub name: String,
    pub when: AutomationWhen,
    pub machine: String,
    pub wish: Opening,
    pub condition: String,
}
