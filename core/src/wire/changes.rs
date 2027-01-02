use serde::{Deserialize, Serialize};

use super::basic::Whole;
use super::sessions::Talk;

/// What is different in the folder of a session.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Changes {
    /// Empty: the folder is in no repository, or on no branch.
    pub branch: String,
    /// The branch that it goes into, and since which this is told. Empty: since the last commit.
    pub base: String,
    /// Commits that it has and the one it goes into has not. Nil where the service is too old to say.
    pub commits: Option<Whole>,
    pub files: Vec<ChangesFile>,
    /// Files that were too many to tell.
    pub more: Whole,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ChangesFile {
    pub path: String,
    /// What it was called before. Empty where that is the same.
    pub old: String,
    pub status: ChangesStatus,
    pub added: Whole,
    pub removed: Whole,
    /// Not text, or not to be shown.
    pub is_binary: bool,
    /// It goes on after the last line here.
    pub is_cut: bool,
    pub pieces: Vec<ChangesPiece>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum ChangesStatus {
    New,
    Gone,
    Moved,
    #[default]
    #[serde(other)]
    Changed,
}

/// Lines that stand together.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
#[serde(from = "Piece")]
pub struct ChangesPiece {
    /// What they are in, such as a function.
    pub head: String,
    pub lines: Vec<ChangesLine>,
}

/// A line with its number before and now. One that came had none, and one that went has none.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ChangesLine {
    pub old: Option<Whole>,
    pub new: Option<Whole>,
    pub text: String,
}

/// As the service sends it: each line with its sign, and where the first is.
#[derive(Deserialize)]
struct Piece {
    old: i64,
    new: i64,
    head: String,
    lines: Vec<String>,
}

impl From<Piece> for ChangesPiece {
    fn from(piece: Piece) -> Self {
        let (mut old, mut new) = (piece.old, piece.new);
        let lines = piece.lines.into_iter().map(|line| {
            let (sign, text) = (line.chars().next(), line.get(1..).unwrap_or_default().to_owned());
            let next = |is_there: bool, at: &mut i64| {
                is_there.then(|| {
                    *at += 1;
                    Whole(*at - 1)
                })
            };
            ChangesLine { old: next(sign != Some('+'), &mut old), new: next(sign != Some('-'), &mut new), text }
        });
        ChangesPiece { head: piece.head, lines: lines.collect() }
    }
}

/// What the owner has to say about a line.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ChangesNote {
    pub path: String,
    pub line: ChangesLine,
    pub text: String,
}

/// The notes as they are said to the agent, file by file and from the first line to the last.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn notes_said(notes: Vec<ChangesNote>) -> String {
    let mut notes = notes;
    notes.sort_by_key(|note| (note.path.clone(), note.line.new.or(note.line.old).map(|at| at.0)));
    let told = notes.iter().map(|note| {
        let (sign, at, was) = match (note.line.old, note.line.new) {
            (Some(at), None) => ("-", at.0, " (removed)"),
            (None, Some(at)) => ("+", at.0, ""),
            (_, at) => (" ", at.map_or(0, |at| at.0), ""),
        };
        format!("`{}:{at}`{was}\n```diff\n{sign}{}\n```\n{}", note.path, note.line.text, note.text.trim())
    });
    format!("My notes on your changes. Take up each of them.\n\n{}", told.collect::<Vec<_>>().join("\n\n"))
}

/// The sessions in which some words were said.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Sought {
    pub found: Vec<SoughtTalk>,
    /// Machines that did not answer.
    pub away: Vec<String>,
    /// False: there was no time to look at all of them.
    pub is_whole: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SoughtTalk {
    #[serde(flatten)]
    pub talk: Talk,
    pub places: Vec<SoughtPlace>,
}

/// A line with the words.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SoughtPlace {
    /// `user` or `text`, as in what was said.
    pub kind: String,
    pub text: String,
}
