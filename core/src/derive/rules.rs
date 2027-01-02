use std::sync::LazyLock;

use regex::Regex;

/// A piece of a form such as `{type}({scope}): {subject}`.
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct RulesPiece {
    pub text: String,
    /// What stands between the braces. Nil for the text around them.
    pub part: Option<String>,
}

static PART: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\{([a-z]+)\}").expect("the pattern is well formed"));

/// A form, cut where its parts begin and end.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn rules_pieces(form: &str) -> Vec<RulesPiece> {
    let (mut pieces, mut at) = (Vec::new(), 0);
    let plain = |text: &str| RulesPiece { text: text.to_owned(), part: None };
    for found in PART.captures_iter(form) {
        let whole = found.get_match();
        if whole.start() > at {
            pieces.push(plain(&form[at..whole.start()]));
        }
        pieces.push(RulesPiece { text: whole.as_str().to_owned(), part: Some(found[1].to_owned()) });
        at = whole.end();
    }
    if at < form.len() {
        pieces.push(plain(&form[at..]));
    }
    pieces
}

/// A path or a name as it would come out.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn rules_example(form: &str, project: &str, repository: &str, root: &str) -> String {
    let told = |part: &str| match part {
        "root" => Some(root),
        "project" => Some(project),
        "repo" => Some(repository),
        "type" => Some("feat"),
        "scope" => Some("cart"),
        "topic" => Some("remember-items"),
        "subject" => Some("remember the items"),
        "date" => Some("0903"),
        _ => None,
    };
    rules_pieces(form).iter().map(|piece| piece.part.as_deref().and_then(told).unwrap_or(&piece.text)).collect()
}
