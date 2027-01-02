use std::sync::LazyLock;

use regex::Regex;

use crate::wire::projects::Need;

/// A version, and not a commit in short, which begins with a digit at times.
static VERSION: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[\^~>=v ]*(\d+(?:\.\d+)*)([-+ ].*)?$").expect("the pattern is well formed"));

fn numbers(version: &str) -> Option<Vec<u64>> {
    let found = VERSION.captures(version)?;
    Some(found[1].split('.').filter_map(|part| part.parse().ok()).collect())
}

impl Need {
    pub(crate) fn settle(&mut self) {
        self.is_behind = self.falls_behind().unwrap_or(false);
    }

    fn falls_behind(&self) -> Option<bool> {
        let (asked, latest) = (numbers(&self.version)?, numbers(&self.latest)?);
        // `^1.2.3` takes any 1, and `^0.2.3` any 0.2; `~1.2.3` takes any 1.2.
        let fixed = match self.version.as_bytes().first() {
            Some(b'^') => asked.iter().position(|part| *part > 0).unwrap_or(0) + 1,
            Some(b'~') => 2,
            _ => asked.len(),
        };
        Some(asked[..fixed.min(asked.len())] < latest[..fixed.min(latest.len())])
    }
}
