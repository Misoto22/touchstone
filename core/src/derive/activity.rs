use std::sync::LazyLock;

use regex::RegexSet;

use crate::wire::control::JobKind;
use crate::wire::projects::{Run, Step};

/// What is being done this moment, by an agent, by GitHub or by a machine.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum Activity {
    #[default]
    Reading,
    Writing,
    Testing,
    Reviewing,
    Talking,
    Proposing,
    Checking,
    Deploying,
    Upgrading,
    Building,
    Starting,
    // What a check is at, where its step says so.
    Installing,
    Linting,
    Scanning,
    Packing,
    Browsing,
    Releasing,
}

/// As people call the steps of their workflows. The first that fits counts.
const WORDS: [(Activity, &str); 9] = [
    (
        Activity::Installing,
        r"^(post )?(set ?up|install|check ?out|cache|initiali[sz]e|download|restore|find|load)\b|/checkout|setup-|\bsync\b",
    ),
    (Activity::Deploying, r"deploy|publish|\bpages\b|rollout"),
    (Activity::Releasing, r"release|changelog|\btag\b|version"),
    (Activity::Browsing, r"e2e|end.to.end|playwright|browser|chromium|accessib|acceptance|screenshot"),
    (Activity::Scanning, r"secur|codeql|trivy|secret|vulnerab|\baudit|\bscan"),
    (Activity::Packing, r"docker|image|container|buildx|bundle|\bbuild"),
    (Activity::Testing, r"test|pytest|spec\b"),
    (
        Activity::Linting,
        r"lint|ruff|format|type.?check|mypy|\btsc\b|eslint|shellcheck|valid|harness|polic|\btitle\b|\bcheck",
    ),
    (Activity::Upgrading, r"dependabot|renovate|graph update"),
];

static SET: LazyLock<RegexSet> = LazyLock::new(|| {
    RegexSet::new(WORDS.map(|(_, words)| format!("(?i){words}"))).expect("the patterns above are well formed")
});

impl Activity {
    pub fn of(words: &str) -> Option<Activity> {
        SET.matches(words).iter().next().map(|at| WORDS[at].0)
    }

    /// By the step a run is at, and while it writes by the tool it has in hand.
    pub fn of_run(run: &Run) -> Activity {
        if run.r#loop == Run::UPGRADE {
            return Activity::Upgrading;
        }
        match run.current().map(|stage| stage.name) {
            Some(Step::Repair) => match run.tool.as_str() {
                "Read" | "Grep" | "Glob" | "LS" | "WebFetch" | "WebSearch" => Activity::Reading,
                "Bash" => Activity::Testing,
                _ => Activity::Writing,
            },
            Some(Step::Reproduce | Step::Verify) => Activity::Testing,
            Some(Step::Review) => Activity::Reviewing,
            Some(Step::Publish | Step::Update) => Activity::Proposing,
            Some(Step::Revisit | Step::Respond) => Activity::Talking,
            Some(Step::Scout | Step::Observe | Step::Other) | None => Activity::Reading,
        }
    }

    pub fn of_job(kind: JobKind) -> Activity {
        match kind {
            JobKind::Build => Activity::Building,
            JobKind::Update | JobKind::Install => Activity::Upgrading,
            JobKind::Ci => Activity::Deploying,
            JobKind::Start | JobKind::Restart | JobKind::SignIn | JobKind::SignOut | JobKind::Other => {
                Activity::Starting
            }
        }
    }
}
