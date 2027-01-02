//! The MCP servers and skills of the agents: the ones that all share, those of each program, and what is on where.
use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use super::basic::Whole;

/// A server that every provider gets. It names the variables with its keys, and holds none.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct McpServer {
    pub name: String,
    /// Either what is run on the machine of the session, or where it answers.
    pub command: String,
    pub args: Vec<String>,
    pub url: String,
    /// Of the machine, which the command is given.
    pub variables: Vec<String>,
    /// The variable with the token that the address wants.
    pub bearer: String,
}

/// What somebody switched. What is not named is as it was before.
#[derive(Debug, Clone, PartialEq, Eq, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
#[serde(default)]
pub struct KitSwitches {
    pub servers: HashMap<String, bool>,
    pub skills: HashMap<String, bool>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum KitKind {
    Servers,
    Skills,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Kit {
    pub servers: Vec<McpServer>,
    pub usual: KitSwitches,
    pub projects: HashMap<String, KitSwitches>,
    /// Kept for all machines and programs.
    #[serde(default)]
    pub skills: Vec<KitAbout>,
    /// Where all of this is kept, on the machine of the service.
    #[serde(default)]
    pub folder: String,
    pub machines: Vec<KitMachine>,
}

/// A skill in a line.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitAbout {
    pub name: String,
    pub about: String,
}

/// What became of the things that are kept for all, on one machine.
#[derive(Debug, Clone, PartialEq, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitLaid {
    /// By name: `laid`, `own` where something else has that name, `changed` where somebody wrote on there.
    pub skills: HashMap<String, String>,
    pub servers: Vec<KitLaidServer>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitLaidServer {
    pub name: String,
    pub provider: String,
    pub state: String,
    #[serde(default)]
    pub problem: String,
}

/// What one machine has.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitMachine {
    pub machine: String,
    pub problem: String,
    /// It has answered once.
    pub is_asked: bool,
    #[serde(default)]
    pub servers: Vec<KitFound>,
    #[serde(default)]
    pub skills: Vec<KitFoundSkill>,
    #[serde(default)]
    pub laid: KitLaid,
    /// How servers stood when Claude Code was last started there, also the shared ones.
    #[serde(default)]
    pub states: HashMap<String, String>,
    /// Variables of shared servers that are not laid down there.
    #[serde(default)]
    pub missing: Vec<String>,
    /// All that was used lately is counted.
    #[serde(default)]
    pub is_counted: bool,
}

/// A server that a program has by itself.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitFound {
    pub name: String,
    pub provider: String,
    /// What it runs or where it answers, without what may be a key.
    pub line: String,
    pub is_remote: bool,
    pub command: String,
    pub args: Vec<String>,
    /// Nothing had to be left out of the line.
    pub is_whole: bool,
    pub variables: Vec<String>,
    pub bearer: String,
    pub has_login: bool,
    /// Its own program has it switched off.
    pub is_off: bool,
    pub state: String,
    /// As the server calls itself.
    #[serde(default)]
    pub title: String,
    /// A PNG, by its address or as it is.
    #[serde(default)]
    pub icon: String,
    #[serde(default)]
    pub tools: Whole,
    /// Skills that it brings along.
    #[serde(default)]
    pub skills: Vec<KitAbout>,
    /// In the last 90 days. Nil where nobody knows.
    pub uses: Option<Whole>,
    /// Seconds since 1970.
    pub last: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitFoundSkill {
    pub name: String,
    pub about: String,
    pub providers: Vec<String>,
    /// More than one where the folders of that machine differ.
    #[serde(default)]
    pub versions: Whole,
    /// The folder from which something else keeps it up to date.
    #[serde(default)]
    pub kept_by: String,
    pub is_off: bool,
    pub uses: Option<Whole>,
    pub last: Option<f64>,
}
