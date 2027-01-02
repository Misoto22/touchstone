use serde::{Deserialize, Serialize};

use super::basic::{Time, Whole};
use crate::derive::activity::Activity;
use crate::derive::going::Going;

/// The owner's machines, the simulators on the one that runs the service, and what is being done with either.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Control {
    pub at: Time,
    pub machines: Vec<Machine>,
    pub simulators: Vec<Simulator>,
    /// What can be built and put on a simulator.
    pub apps: Vec<Buildable>,
    pub jobs: Vec<Job>,
    /// Turns speech into words. Nil where the service is too old to say.
    pub hears: Option<bool>,
    /// Of Touchstone on that computer.
    pub version: Option<String>,
    pub reach: Option<ControlReach>,
    /// What the machines do for their owner.
    #[serde(skip)]
    pub going: Vec<Going>,
}

/// What the owner has let the app reach through that computer.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ControlReach {
    /// Nil where the service is older than this.
    pub screens: Option<bool>,
    pub terminals: Option<bool>,
    pub sessions: bool,
    /// Agents may write to those of other sessions. Nil where the service is older than this.
    pub talk: Option<bool>,
    pub simulators: bool,
    pub dictation: bool,
    pub app_store: bool,
    pub search_account: bool,
    pub cloudflare: bool,
    pub ci: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Machine {
    pub id: String,
    pub name: String,
    /// The one that runs the service.
    pub is_here: bool,
    pub problem: String,
    /// When it answered last. Nil until it has once.
    pub read: Option<Time>,
    pub is_asking: bool,
    /// What is brought up to date every night without being asked.
    pub automatic: Vec<String>,
    pub system: String,
    pub version: String,
    pub model: String,
    pub cores: Whole,
    pub memory_used: f64,
    pub memory_total: f64,
    pub disk_used: f64,
    pub disk_total: f64,
    pub load: f64,
    pub booted: Option<Time>,
    pub battery: Option<f64>,
    pub needs_restart: bool,
    pub graphics: Option<MachineGraphics>,
    pub network: MachineNetwork,
    pub tools: Vec<MachineTool>,
    pub updates: Vec<MachineUpdate>,
    pub containers: Vec<MachineContainer>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MachineTool {
    pub name: String,
    pub version: String,
    /// The newer version that another machine has, or empty.
    pub behind: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MachineUpdate {
    /// Who brings it: `brew`, `cask`, `apt`, `system` or `store`.
    pub source: String,
    pub name: String,
    pub old: String,
    pub new: String,
    pub needs_restart: bool,
    pub is_security: bool,
    /// It can be installed from here. The others are done at the machine.
    pub is_ours: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MachineGraphics {
    pub name: String,
    /// From 0 to 1.
    pub used: f64,
    pub memory: f64,
    pub memory_total: f64,
    pub celsius: f64,
}

/// How it is connected, and roughly where it stands.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MachineNetwork {
    pub kind: MachineNetworkKind,
    pub address: String,
    /// Megabits a second, or 0.
    pub speed: Whole,
    pub zone: String,
    pub tailnet: String,
    /// The city of the nearest relay of Tailscale, or empty.
    pub near: String,
    pub latitude: Option<f64>,
    pub longitude: Option<f64>,
    /// From the computer that serves and back. Nil for that one.
    pub milliseconds: Option<f64>,
    /// The relay it goes through. Empty: straight.
    pub relay: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum MachineNetworkKind {
    Wifi,
    Cable,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MachineContainer {
    pub name: String,
    pub is_running: bool,
    pub status: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Simulator {
    pub udid: String,
    pub name: String,
    pub kind: SimulatorKind,
    pub platform: String,
    pub version: String,
    pub is_on: bool,
    /// Its screen can be seen and touched from here.
    pub is_open: bool,
    /// What is around its screen, where that is known.
    pub shell: Option<Shell>,
}

/// The outside of a device as a picture that is clear where the screen is. Shares are of the picture, from its top left corner.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Shell {
    pub model: String,
    /// Another drawing of the same device has another one.
    pub mark: String,
    /// Of the picture: how wide for each pixel of its height.
    pub ratio: f64,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    /// How round the screen is, as a share of its width.
    pub round: f64,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum SimulatorKind {
    Iphone,
    Ipad,
    Tv,
    Watch,
    Vision,
    #[default]
    #[serde(other)]
    Other,
}

/// What a new one can be made of.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SimulatorSystem {
    pub id: String,
    pub name: String,
    pub models: Vec<SimulatorSystemModel>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SimulatorSystemModel {
    pub id: String,
    pub name: String,
    pub kind: SimulatorKind,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SimulatorSystems {
    pub systems: Vec<SimulatorSystem>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SimulatorInstalled {
    pub id: String,
    pub name: String,
    pub version: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SimulatorApps {
    pub apps: Vec<SimulatorInstalled>,
}

/// One thing to do with it.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SimulatorWish {
    #[serde(skip)]
    pub action: String,
    /// Of a finger: shares of the screen from its top left corner, and the second.
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub path: Option<Vec<Vec<f64>>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub button: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub app: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub url: Option<String>,
}

/// An app as it lies in one checkout.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Buildable {
    pub id: String,
    pub name: String,
    /// Its folder, below the one with all code.
    pub place: String,
    pub branch: String,
    pub platforms: Vec<String>,
}

/// Something that takes a while on a machine.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Job {
    pub id: String,
    pub kind: JobKind,
    pub title: String,
    /// The machine or the simulator.
    pub target: String,
    pub started: Time,
    pub finished: Option<Time>,
    /// Nil while it goes on.
    pub ok: Option<bool>,
    /// From 0 to 1, nil where nobody knows.
    pub share: Option<f64>,
    pub detail: String,
    /// The last it printed.
    pub lines: Vec<String>,
    /// What it waits for from its owner.
    pub question: Option<JobQuestion>,
    /// What it does this moment.
    #[serde(skip)]
    pub activity: Activity,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum JobKind {
    Build,
    Start,
    Update,
    Restart,
    Install,
    SignIn,
    SignOut,
    Ci,
    #[default]
    #[serde(other)]
    Other,
}

/// That a page is opened, and mostly what that page then says.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct JobQuestion {
    pub url: String,
    /// To be typed there.
    pub code: String,
    /// The page gives a code, which the job wants.
    pub wants_answer: bool,
}

/// How a machine is this moment, and how it was over the last hours. What it does not tell is nil.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Vitals {
    /// Why it does not say how it is, or empty.
    pub problem: String,
    pub now: Option<VitalsNow>,
    pub past: Vec<VitalsPast>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct VitalsProcess {
    pub name: String,
    /// Processor cores it keeps busy.
    pub used: f64,
    /// In bytes.
    pub memory: f64,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct VitalsNow {
    /// Shares from 0 to 1.
    pub processor: Option<f64>,
    pub graphics: Option<f64>,
    pub battery: Option<f64>,
    /// `used`, `charging`, `full`, or `held` where it is plugged in and charges no further.
    #[serde(default)]
    pub charge: String,
    /// In bytes.
    pub memory: Option<f64>,
    pub memory_total: Option<f64>,
    pub swap: Option<f64>,
    pub disk: Option<f64>,
    pub disk_total: Option<f64>,
    /// In bytes a second.
    pub received: Option<f64>,
    pub sent: Option<f64>,
    pub celsius: Option<f64>,
    pub graphics_celsius: Option<f64>,
    pub watts: Option<f64>,
    /// In words, such as `nominal`.
    pub thermal: Option<String>,
    /// Turns a minute.
    pub fans: Option<Vec<f64>>,
    /// Of the memory, in gigabytes a second.
    pub bandwidth: Option<f64>,
    pub processes: Option<Vec<VitalsProcess>>,
}

/// One of about every minute.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct VitalsPast {
    pub at: Time,
    /// Shares from 0 to 1.
    pub processor: Option<f64>,
    pub memory: Option<f64>,
    pub graphics: Option<f64>,
    pub celsius: Option<f64>,
    /// In bytes a second.
    pub received: Option<f64>,
    pub sent: Option<f64>,
}

/// What a machine is used for, and by whom.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Uses {
    pub at: Option<Time>,
    pub problem: String,
    pub shares: Vec<UsesShare>,
    pub models: Vec<UsesKept>,
}

/// What goes together, such as a session with all that it started.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct UsesShare {
    pub kind: UsesShareKind,
    pub name: String,
    pub project: String,
    pub session: String,
    /// In cores, so that it can be more than 1.
    pub used: f64,
    pub memory: f64,
    /// Bytes on the graphics card.
    pub graphics: f64,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum UsesShareKind {
    Session,
    Ci,
    Project,
    Pictures,
    Models,
    Simulators,
    Build,
    Containers,
    Database,
    Browser,
    #[default]
    #[serde(other)]
    Other,
}

/// A model on its disk.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct UsesKept {
    pub name: String,
    pub size: f64,
    pub r#use: String,
}

/// The worktrees of a machine, the main one of each repository before the others.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Trees {
    pub at: Option<Time>,
    pub problem: String,
    pub trees: Vec<Tree>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Tree {
    pub folder: String,
    pub project: String,
    /// Empty: none is checked out.
    pub branch: String,
    /// The branch that the others go into.
    pub base: String,
    pub is_main: bool,
    /// In seconds since 1970.
    pub made: f64,
    /// Not committed, and committed but nowhere else.
    pub files: Whole,
    pub commits: Whole,
    /// All of it went into the base, or nothing was committed in it yet.
    pub is_merged: bool,
    pub is_new: bool,
    pub why: TreeStays,
    /// The program that is open in it.
    pub by: String,
    /// The session that worked there last.
    pub provider: String,
    pub session: String,
    /// The bytes that are free without it. None: not measured yet.
    pub size: Option<f64>,
    pub is_leaving: bool,
    /// Why putting it away failed.
    pub problem: String,
}

/// Why a worktree cannot be put away.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum TreeStays {
    /// It can: nothing would be lost.
    #[serde(rename = "")]
    Free,
    Main,
    Session,
    Open,
    Locked,
    Files,
    Commits,
    /// Nobody knows what is in it, as with a word from a later service.
    #[default]
    #[serde(other)]
    Unread,
}

/// What has to be so that the computer answers at any time, also after a restart.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Lasting {
    pub at: Time,
    pub conditions: Vec<LastingCondition>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct LastingCondition {
    /// `service`, `awake`, `tailscale`, `docker`, `agents` or `restart`.
    pub name: String,
    /// `ok`, `missing`, or `person` where nothing is wrong but somebody is needed.
    pub state: String,
    /// What puts it right, on the computer.
    pub command: String,
}

/// The screen of a Mac, and what macOS lets us do with it.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MacScreen {
    pub sees: bool,
    pub touches: bool,
    pub is_locked: bool,
    /// The app in front.
    pub front: String,
    pub screens: Vec<MacScreenDisplay>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MacScreenDisplay {
    pub id: Whole,
    pub name: String,
    pub width: Whole,
    pub height: Whole,
}

/// Only what matters for the action is sent.
#[derive(Debug, Clone, Default, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MacScreenWish {
    pub act: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub screen: Option<Whole>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub width: Option<Whole>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub number: Option<u32>,
    /// Shares of the screen from its top left corner.
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub at: Option<Vec<f64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub side: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub count: Option<Whole>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub by: Option<Vec<f64>>,
    /// Of a finger that scrolls: `began`, `changed` or `ended`, and then how many screens a second it had.
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub phase: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub speed: Option<Vec<f64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub button: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub with: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub app: Option<String>,
}

/// Why something was not done.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MacScreenRefused {
    pub refused: Option<String>,
    /// Nil where the service is older than this.
    pub code: Option<Whole>,
    pub problem: String,
}
