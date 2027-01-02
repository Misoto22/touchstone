use std::fmt;

use serde::Deserialize;
use serde::de::DeserializeOwned;

use crate::http::Reply;

/// Why nothing could be read, as the reader needs to know it: what happened and what to do.
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Error))]
pub enum Trouble {
    /// This device has no connection.
    Offline,
    /// Nothing answers there.
    Away,
    /// It was not reached through Tailscale, so nobody says who asks.
    Unnamed,
    /// This Tailscale account may not look.
    Refused,
    /// Something answered that is not Touchstone.
    Stranger,
    /// Touchstone answered, and with something this app does not know: one of the two is older.
    Mismatch,
    Fault,
    /// What the service itself says.
    Told {
        problem: String,
    },
}

impl fmt::Display for Trouble {
    fn fmt(&self, to: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Trouble::Told { problem } => to.write_str(problem),
            other => write!(to, "{other:?}"),
        }
    }
}

impl std::error::Error for Trouble {}

#[derive(Deserialize)]
struct Problem {
    problem: String,
}

impl Trouble {
    /// What an answer that is none says.
    pub(crate) fn of(reply: &Reply) -> Trouble {
        match reply.status {
            401 => Trouble::Unnamed,
            403 => Trouble::Refused,
            500 => Trouble::Fault,
            // Tailscale Serve itself, with nothing behind it.
            502..=504 => Trouble::Away,
            // It says itself why not, such as that something is no longer there.
            _ => match serde_json::from_slice::<Problem>(&reply.body) {
                Ok(Problem { problem }) => Trouble::Told { problem },
                Err(_) => Trouble::Stranger,
            },
        }
    }
}

/// Reads what the service wrote. An object that is not as it should be is from another version, and anything else from
/// another program.
pub(crate) fn read<Answer: DeserializeOwned>(body: &[u8]) -> Result<Answer, Trouble> {
    serde_json::from_slice(body).map_err(|_| match serde_json::from_slice(body) {
        Ok(serde_json::Value::Object(_)) => Trouble::Mismatch,
        _ => Trouble::Stranger,
    })
}
