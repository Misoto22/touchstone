use std::sync::LazyLock;

use regex::Regex;

use crate::wire::projects::DevelopmentCommit;

/// What a commit or a pull request says it does, read as Conventional Commits: `fix(login): keep the session (#12)`.
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Headline {
    pub kind: HeadlineKind,
    pub words: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum HeadlineKind {
    Feature,
    Fix,
    Speed,
    Docs,
    Upkeep,
    Other,
}

// The number leads to where the row leads already.
static NUMBER: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\s*\(#\d+\)$").expect("the pattern is well formed"));
static TYPE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^([a-z]+)(\([^)]*\))?!?:\s*").expect("the pattern is well formed"));
static RELEASE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r": release \S*\d").expect("the pattern is well formed"));

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn headline(title: &str) -> Headline {
    let title = NUMBER.replace(title, "");
    let Some(found) = TYPE.captures(&title) else {
        return Headline { kind: HeadlineKind::Other, words: title.into_owned() };
    };
    let kind = match &found[1] {
        "feat" => HeadlineKind::Feature,
        "fix" | "revert" => HeadlineKind::Fix,
        "perf" => HeadlineKind::Speed,
        "docs" | "content" => HeadlineKind::Docs,
        _ => HeadlineKind::Upkeep,
    };
    let mut rest = title[found[0].len()..].chars();
    let first: String = rest.next().into_iter().flat_map(char::to_uppercase).collect();
    Headline { kind, words: first + rest.as_str() }
}

impl DevelopmentCommit {
    pub(crate) fn settle(&mut self) {
        self.is_merge = self.title.starts_with("Merge pull request #") || self.title.starts_with("Merge branch ");
        self.is_news = !self.is_merge && !(self.title.starts_with("chore") && RELEASE.is_match(&self.title));
    }
}
