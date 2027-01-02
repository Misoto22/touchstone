//! What this process is told when it starts.

use std::path::PathBuf;

use hyper::HeaderMap;

/// Set by `tailscale serve`, which removes it from what it receives.
const LOGIN: &str = "tailscale-user-login";

pub struct Settings {
    /// A directory of its own, which nobody else may open.
    pub place: PathBuf,
    /// What starts Python, as it would be started without this process.
    pub command: Vec<String>,
    pub port: u16,
    pub who: Who,
}

/// Who may have an answer before Python is there to say so. It reads the same options.
#[derive(Default)]
pub struct Who {
    allowed: Vec<String>,
    local: bool,
}

impl Settings {
    /// `--place DIRECTORY -- COMMAND...`. The port and who may look stand in the command.
    pub fn read(mut given: impl Iterator<Item = String>) -> Result<Self, String> {
        const USAGE: &str = "touchstone-front --place DIRECTORY -- COMMAND...";
        if given.next().as_deref() != Some("--place") {
            return Err(USAGE.into());
        }
        let place = given.next().map(PathBuf::from).ok_or(USAGE)?;
        if given.next().as_deref() != Some("--") {
            return Err(USAGE.into());
        }
        let command: Vec<String> = given.collect();
        if command.is_empty() {
            return Err(USAGE.into());
        }
        let port = values(&command, "--port").pop().ok_or("the command names no --port")?;
        let port = port.parse().map_err(|_| format!("{port} is no port"))?;
        let who = Who {
            allowed: values(&command, "--allow").iter().map(|name| name.to_lowercase()).collect(),
            local: command.iter().any(|each| each == "--local"),
        };
        Ok(Self { place, command, port, who })
    }

    pub fn socket(&self) -> PathBuf {
        self.place.join("serve.sock")
    }
}

impl Who {
    pub fn admits(&self, headers: &HeaderMap) -> bool {
        match headers.get(LOGIN) {
            None => self.local,
            Some(login) => login.to_str().is_ok_and(|login| self.allowed.contains(&login.to_lowercase())),
        }
    }
}

fn values(command: &[String], option: &str) -> Vec<String> {
    let mut found = Vec::new();
    for (at, each) in command.iter().enumerate() {
        if each == option {
            found.extend(command.get(at + 1).cloned());
        } else if let Some(value) = each.strip_prefix(option).and_then(|rest| rest.strip_prefix('=')) {
            found.push(value.into());
        }
    }
    found
}
