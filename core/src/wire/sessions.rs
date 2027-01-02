use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use super::basic::{Time, Whole, read_if_any};
use super::changes::ChangesFile;
use super::kit::KitSwitches;
use super::pulls::PullBrief;

/// The sessions with an agent on every machine, and where new ones can begin.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Talks {
    pub at: Time,
    pub environments: Vec<TalksPlace>,
    pub sessions: Vec<Talk>,
    pub waiting: Vec<TalksWaiting>,
}

/// A machine as a place to work at.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalksPlace {
    pub machine: String,
    pub name: String,
    pub is_here: bool,
    pub problem: String,
    /// It has answered once.
    pub is_known: bool,
    pub programs: Vec<TalksPlaceProgram>,
    pub folders: Vec<TalksPlaceFolder>,
    pub usual: Manner,
    pub root: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalksPlaceProgram {
    pub id: String,
    pub is_installed: bool,
    pub is_signed_in: bool,
}

/// A checkout or a worktree.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalksPlaceFolder {
    pub name: String,
    pub project: String,
    pub folder: String,
    pub branch: String,
    /// Not a worktree of another one.
    pub is_main: bool,
}

/// Said, and not at the session yet.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalksWaiting {
    pub id: Whole,
    pub at: Time,
    pub machine: String,
    pub provider: String,
    pub session: String,
    pub text: String,
    pub folder: String,
    pub state: TalksWaitingState,
    pub problem: String,
    /// For when the session is done with what it does.
    #[serde(default)]
    pub later: bool,
    /// How many files go along.
    #[serde(default)]
    pub files: Option<Whole>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum TalksWaitingState {
    Waiting,
    Going,
    Failed,
    Unsure,
    #[default]
    #[serde(other)]
    Other,
}

/// Which model works, how hard it thinks, and what it may do by itself.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Manner {
    pub provider: String,
    pub name: String,
    pub effort: String,
    pub mode: MannerMode,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum MannerMode {
    Plan,
    Edits,
    Auto,
}

/// One session with an agent.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Talk {
    pub id: String,
    pub machine: String,
    pub provider: String,
    pub title: String,
    pub folder: String,
    pub project: String,
    pub model: Option<String>,
    pub effort: Option<String>,
    pub mode: Option<String>,
    /// Seconds since 1970.
    pub updated: f64,
    /// Begun from here, and at work.
    pub is_running: bool,
    /// Open in another program, such as a terminal.
    pub is_elsewhere: bool,
    pub is_ours: bool,
    /// Tokens that the model had before it last, and how many fit. 0: nobody knows.
    pub context: Option<Whole>,
    pub room: Option<Whole>,
    /// Put away by its owner. Nil where the service is too old to say.
    pub is_archived: Option<bool>,
    /// What its owner calls it. Empty or nil: nothing of their own.
    pub label: Option<String>,
    pub is_pinned: Option<bool>,
    /// What kind of work it was, and what about, by the rules for names. Empty or nil: nobody knows.
    pub category: Option<String>,
    pub subject: Option<String>,
    /// The category that its owner chose.
    pub own_category: Option<String>,
    /// It was last begun with the Chrome of that machine.
    pub uses_chrome: Option<bool>,
    /// MCP servers and skills that its owner switched for it alone.
    pub switches: Option<KitSwitches>,
    /// It goes on only when its owner has answered.
    pub is_asking: Option<bool>,
    /// The pull request of its branch, as far as it is known without asking GitHub.
    pub pull: Option<PullBrief>,
}

/// Where a session is. The same one is never in two places.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalkKey {
    pub machine: String,
    pub provider: String,
    pub id: String,
}

/// A piece of what was said in a session.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Saying {
    pub session: Option<Talk>,
    pub items: Vec<SayingItem>,
    /// Where the piece begins and ends in the record of the session.
    pub start: Whole,
    pub next: Whole,
    pub is_running: bool,
    pub problem: String,
    /// What it wants to know before it goes on, the first one first.
    #[serde(default)]
    pub asks: Vec<TalkAsk>,
}

/// Something that only the owner can answer.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalkAsk {
    pub id: String,
    /// Seconds since 1970.
    pub at: f64,
    pub tool: String,
    pub kind: TalkAskKind,
    /// The command, the file or the plan that it is about.
    pub text: String,
    /// What the agent says that is for.
    #[serde(default)]
    pub about: String,
    /// It can be allowed for as long as the session is open.
    #[serde(default)]
    pub can_remember: bool,
    #[serde(default)]
    pub questions: Vec<TalkAskQuestion>,
    /// What it would write, line by line.
    #[serde(default)]
    pub files: Vec<ChangesFile>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum TalkAskKind {
    Question,
    Plan,
    #[default]
    #[serde(other)]
    Permission,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalkAskQuestion {
    pub question: String,
    pub header: String,
    pub is_multiple: bool,
    pub options: Vec<TalkAskOption>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalkAskOption {
    pub label: String,
    pub about: String,
}

/// What the owner says to it.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalkVerdict {
    pub ask: String,
    pub allow: bool,
    /// By question: what was chosen, or other words.
    pub answers: HashMap<String, String>,
    /// Why not, or what to do instead.
    pub words: String,
    pub remember: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SayingItem {
    pub kind: SayingItemKind,
    #[serde(default, deserialize_with = "read_if_any")]
    pub at: Option<Time>,
    pub id: Option<String>,
    pub tool: Option<String>,
    pub text: Option<String>,
    pub ok: Option<bool>,
    /// What the owner sent along, by name.
    pub files: Option<Vec<String>>,
    /// Those in what was said, each to be asked for by itself. Empty where the service is too old to say.
    #[serde(default)]
    pub pictures: Vec<SayingPicture>,
    /// How long it was before it was summed up.
    pub tokens: Option<Whole>,
    /// It goes on while the agent does something else.
    pub is_behind: Option<bool>,
    /// Who wrote it or got it, where it went between two sessions.
    pub mail: Option<Mail>,
}

/// Between the agents of two sessions, seen from one of them. It is never a word of the owner.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Mail {
    /// 0: another service carried it, and nothing more is known.
    pub number: Whole,
    pub way: MailWay,
    /// This session wrote it.
    pub is_sent: bool,
    pub state: MailState,
    /// The other session: what it is called, and where it is. Without a session it cannot be opened.
    pub name: String,
    pub project: String,
    pub machine: String,
    pub provider: String,
    pub session: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum MailWay {
    Ask,
    Reply,
    #[default]
    #[serde(other)]
    Tell,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum MailState {
    Waiting,
    /// Until the owner says something in one of both sessions.
    Held,
    Going,
    Delivered,
    Unsure,
    Failed,
    Stopped,
    /// It waited too long.
    Ended,
    #[default]
    #[serde(other)]
    Other,
}

/// All that the agent of a session and those of others wrote to each other.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Mails {
    /// The owner lets them.
    pub is_on: bool,
    /// The latest first.
    pub threads: Vec<MailThread>,
}

/// With one other session.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MailThread {
    pub pair: String,
    pub name: String,
    pub project: String,
    pub machine: String,
    pub provider: String,
    pub session: String,
    /// The owner lets nothing more through.
    pub is_stopped: bool,
    /// The first first.
    pub letters: Vec<MailLetter>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct MailLetter {
    pub number: Whole,
    pub at: Time,
    pub way: MailWay,
    pub is_sent: bool,
    pub text: String,
    pub state: MailState,
}

/// A picture that came with what was said. Another picture never has the same id.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SayingPicture {
    pub id: String,
    pub width: Whole,
    pub height: Whole,
    pub r#type: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum SayingItemKind {
    User,
    Text,
    Tool,
    Ended,
    Finished,
    Note,
    /// From the agent of another session, or to one.
    Mail,
    #[default]
    #[serde(other)]
    Other,
}

/// One thing that a tool did: what it was asked for, and what came of it.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SayingUse {
    pub kind: SayingUseKind,
    /// The command, the words that were looked for, or what another agent was asked.
    pub said: String,
    /// Of a command its end, and of anything else its beginning.
    pub answer: String,
    /// Letters of the answer that are not here.
    pub cut: Whole,
    /// What was written, or the lines that were read.
    pub files: Vec<ChangesFile>,
    pub hits: Vec<SayingUseHit>,
    /// Hits that are not here.
    pub more: Whole,
    /// How many lines the file has that was read. 0: nobody knows.
    pub lines: Whole,
    /// It has not ended.
    pub is_going: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum SayingUseKind {
    Command,
    Edit,
    Read,
    Search,
    Agent,
    #[default]
    #[serde(other)]
    Other,
}

/// A place that a search found.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SayingUseHit {
    pub path: String,
    pub line: Option<Whole>,
    /// What is in the line. Empty where only the file is known.
    pub text: String,
}

/// What an agent wants to do in a session, as it wrote it down last.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalkPlan {
    #[serde(default, deserialize_with = "read_if_any")]
    pub at: Option<Time>,
    pub tasks: Vec<TalkTask>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalkTask {
    pub title: String,
    /// How it is called while it is done. Empty: the same.
    pub now: String,
    pub state: TalkTaskState,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum TalkTaskState {
    Going,
    Done,
    #[default]
    #[serde(other)]
    Waiting,
}

/// What is said to a session, or begins one.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Opening {
    pub text: String,
    /// What was sent along before, by the words that were given for it.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub files: Vec<String>,
    pub mode: MannerMode,
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub name: String,
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub effort: String,
    /// A model of a server on that machine itself, which a new one then works with.
    #[serde(default)]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub local: String,
    /// With the Chrome of that machine, and the logins in it.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub chrome: bool,
    /// MCP servers and skills for it alone. Nil: as it was.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub switches: Option<KitSwitches>,
    /// Empty: the usual one of the machine.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub provider: String,
    /// `owner/name`. It is cloned where it is not there yet.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub repository: String,
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub folder: String,
    /// In a worktree of its own.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub apart: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub work: Option<OpeningWork>,
    /// The session that it takes over, in the same folder.
    #[serde(skip_serializing_if = "Option::is_none")]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub after: Option<OpeningBefore>,
    /// Goes on in a copy, and leaves the session as it is.
    #[serde(rename = "copy", default)]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub copied: bool,
    /// Only answers, and is in no list until it is kept.
    #[serde(default)]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub aside: bool,
    /// In a copy, what was asked last is asked again, as if nobody had answered it.
    #[serde(default)]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub again: bool,
    /// Only when it is done with what it does now.
    #[serde(default)]
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub later: bool,
}

/// What the work is, from which its branch and its folder get their names.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct OpeningWork {
    pub r#type: String,
    pub scope: String,
    pub topic: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct OpeningBefore {
    pub provider: String,
    pub id: String,
}

/// What came of it: it is there, or it waits for the machine.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Opened {
    pub id: Option<String>,
    pub waiting: Option<Whole>,
}

/// Something that a program does when it is written after a `/`.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TalkCommand {
    pub name: String,
    pub about: String,
    /// What is to be written behind it.
    pub hint: String,
}

/// What the steward of a project makes of its sessions.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Steward {
    pub at: Time,
    pub project: String,
    pub is_working: bool,
    pub problem: String,
    /// Something happened since the report.
    pub is_old: bool,
    pub reported: Option<Time>,
    pub report: Option<StewardReport>,
    pub said: Vec<StewardSaid>,
    pub sessions: Vec<Talk>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StewardReport {
    pub headline: String,
    pub mood: StewardReportMood,
    pub streams: Vec<StewardReportStream>,
    pub asks: Vec<StewardReportAsk>,
    pub orders: Vec<StewardReportOrder>,
    /// To what was asked last.
    pub answer: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum StewardReportMood {
    Calm,
    Busy,
    Waiting,
    Stuck,
    #[default]
    #[serde(other)]
    Other,
}

/// One line of work, which may take several sessions.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StewardReportStream {
    pub title: String,
    pub state: StewardReportStreamState,
    pub line: String,
    pub steps: Vec<StewardReportStreamStep>,
    pub sessions: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum StewardReportStreamState {
    Working,
    Waiting,
    Stuck,
    Done,
    Idle,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StewardReportStreamStep {
    pub title: String,
    pub is_done: bool,
}

/// Something only the owner can say.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StewardReportAsk {
    pub text: String,
    pub session: String,
}

/// What the steward would do next.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StewardReportOrder {
    pub kind: StewardReportOrderKind,
    pub why: String,
    pub session: String,
    pub machine: String,
    pub folder: String,
    pub text: String,
    pub mode: MannerMode,
    pub done: Option<bool>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum StewardReportOrderKind {
    Begin,
    Say,
    Stop,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StewardSaid {
    pub who: String,
    pub text: String,
    pub at: Option<Time>,
}
