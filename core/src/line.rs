//! What is said on the lines that stay open, on which both sides speak when they want.
use serde::{Deserialize, Serialize};

use crate::deed::talk;
use crate::http::part;
use crate::wire::basic::Whole;
use crate::wire::control::{MacScreen, MacScreenRefused, MacScreenWish};
use crate::wire::sessions::{Saying, TalkKey};

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum Line {
    /// What is on the screen of a Mac.
    Screen {
        machine: String,
    },
    Terminal {
        machine: String,
        columns: Whole,
        rows: Whole,
    },
    /// Speech there, and words back.
    Dictation,
    /// What happens in a session, and what it writes while it writes it.
    Flow {
        talk: TalkKey,
        /// Where what is known of its record ends.
        after: Whole,
    },
}

/// Below the address of the service.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn line_path(line: Line) -> String {
    match line {
        Line::Screen { machine } => format!("v1/control/machines/{}/screen", part(&machine)),
        Line::Terminal { machine, columns, rows } => {
            format!("v1/control/machines/{}/terminal?size={}", part(&machine), part(&terminal_size(columns, rows)))
        }
        Line::Dictation => "v1/dictation".into(),
        Line::Flow { talk: key, after } => format!("{}/flow?after={}", talk(&key), after.0),
    }
}

/// How large the terminal is, as the other side wants it told.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn terminal_size(columns: Whole, rows: Whole) -> String {
    serde_json::json!({"columns": columns, "rows": rows}).to_string()
}

/// The shell was ended, and did not only lose its line.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn terminal_has_ended(told: &str) -> bool {
    #[derive(Deserialize)]
    struct Ended {
        #[serde(rename = "ended")]
        _code: i64,
    }
    serde_json::from_str::<Ended>(told).is_ok()
}

/// What a Mac says besides its pictures.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(untagged)]
pub enum MacScreenTold {
    Screen(MacScreen),
    Refused(MacScreenRefused),
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn mac_screen_told(told: &str) -> Option<MacScreenTold> {
    serde_json::from_str(told).ok()
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn mac_screen_wish(wish: &MacScreenWish) -> String {
    written(wish)
}

/// What was heard so far: what stays, and what may still become something else.
#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Heard {
    pub settled: Option<String>,
    pub live: Option<String>,
    pub problem: Option<String>,
    pub is_settled: Option<bool>,
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn dictation_heard(told: &str) -> Option<Heard> {
    serde_json::from_str(told).ok()
}

/// What is said on the line of a session.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(untagged)]
#[allow(clippy::large_enum_variant)]
pub enum FlowTold {
    Saying(Saying),
    Flown(Flown),
}

/// A piece of what a session writes now.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Flown {
    /// Another number is another answer.
    pub id: Whole,
    pub text: String,
    /// It begins the answer, and does not go on with what was told before.
    #[serde(rename = "from", deserialize_with = "is_zero")]
    pub is_first: bool,
    /// Nothing more comes.
    pub is_whole: bool,
}

fn is_zero<'de, D: serde::Deserializer<'de>>(value: D) -> Result<bool, D::Error> {
    Whole::deserialize(value).map(|Whole(from)| from == 0)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn flow_told(told: &str) -> Option<FlowTold> {
    serde_json::from_str(told).ok()
}

fn written(value: &impl Serialize) -> String {
    serde_json::to_string(value).unwrap_or_default()
}
