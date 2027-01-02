use crate::deed::talk;
use crate::derive::Settle;
use crate::derive::outlook::Outlook;
use crate::http::part;
use crate::trouble::{Trouble, read};
use crate::wire::automations::Automations;
use crate::wire::basic::{Time, Whole};
use crate::wire::cloudflare::{Cloudflare, CloudflareSiteMore, CloudflareWorkerMore};
use crate::wire::control::{Control, Lasting, Trees, Uses, Vitals};
use crate::wire::conventions::{Conventions, Runners};
use crate::wire::kit::Kit;
use crate::wire::models::{Provider, ProvidersAnswer, Usage};
use crate::wire::outside::{Deployed, DeployedAnswer, Releases, Websites};
use crate::wire::projects::{CiHelpers, ListedRun, LoopResult, Project, ResultsAnswer, RunsAnswer};
use crate::wire::pulls::SessionPull;
use crate::wire::sessions::{Mails, Steward, TalkKey, Talks};
use crate::wire::studios::{
    GalleryAnswer, LocalMachine, LocalsAnswer, Setup, SetupsAnswer, Studio, StudioWork, StudiosAnswer,
};

/// What pages are made from. Each is read by itself, so that nothing waits for anything else.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum Feed {
    Projects,
    Runs,
    Results,
    Control,
    Lasting,
    Providers,
    Talks,
    Automations,
    /// The sessions that take something of a CI.
    Helpers,
    Conventions,
    /// The MCP servers and skills of the agents.
    Kit,
    Runners,
    Deployed,
    Releases,
    Websites,
    Cloudflare,
    /// The versions, the errors and the month of a Worker, and the month of a site.
    CloudflareWorker {
        id: String,
    },
    CloudflareSite {
        id: String,
    },
    Studios,
    Gallery,
    Locals,
    Setups,
    Usage {
        days: Whole,
    },
    Vitals {
        machine: String,
    },
    Uses {
        machine: String,
    },
    Trees {
        machine: String,
    },
    Steward {
        project: String,
    },
    /// The pull request of a session.
    Pull {
        talk: TalkKey,
    },
    /// What the agent of a session and those of others wrote to each other.
    Mail {
        talk: TalkKey,
    },
}

/// What a feed says, ready to be shown.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[expect(clippy::large_enum_variant, reason = "one at a time is made and given away at once")]
pub enum FeedAnswer {
    /// Only those that changed, the names of all in their order, and all that are shown looked at together.
    Projects {
        changed: Vec<Project>,
        order: Vec<String>,
        outlook: Outlook,
    },
    Runs(Vec<ListedRun>),
    Results(Vec<LoopResult>),
    Control(Control),
    Lasting(Lasting),
    Providers(Vec<Provider>),
    Talks(Talks),
    Automations(Automations),
    Helpers(CiHelpers),
    Conventions(Conventions),
    Kit(Kit),
    Runners(Runners),
    Deployed(Vec<Deployed>),
    Releases(Releases),
    Websites(Websites),
    Cloudflare(Cloudflare),
    CloudflareWorker(CloudflareWorkerMore),
    CloudflareSite(CloudflareSiteMore),
    Studios(Vec<Studio>),
    Gallery(Vec<StudioWork>),
    Locals(Vec<LocalMachine>),
    Setups(Vec<Setup>),
    Usage(Usage),
    Vitals(Vitals),
    Uses(Uses),
    Trees(Trees),
    Steward(Steward),
    Pull(SessionPull),
    Mail(Mails),
}

/// Days over which it is told what the agents brought.
const RESULTS: u32 = 30;

impl Feed {
    pub(crate) fn path(&self) -> String {
        match self {
            Feed::Projects => "v1/projects".into(),
            Feed::Runs => "v1/runs".into(),
            Feed::Results => format!("v1/results?days={RESULTS}"),
            Feed::Control => "v1/control".into(),
            Feed::Lasting => "v1/control/lasting".into(),
            Feed::Providers => "v1/models".into(),
            Feed::Talks => "v1/sessions".into(),
            Feed::Automations => "v1/automations".into(),
            Feed::Helpers => "v1/helpers".into(),
            Feed::Conventions => "v1/conventions".into(),
            Feed::Kit => "v1/kit".into(),
            Feed::Runners => "v1/ci".into(),
            Feed::Deployed => "v1/deployments".into(),
            Feed::Releases => "v1/releases".into(),
            Feed::Websites => "v1/search".into(),
            Feed::Cloudflare => "v1/cloudflare".into(),
            Feed::CloudflareWorker { id } => format!("v1/cloudflare/workers/{}", part(id)),
            Feed::CloudflareSite { id } => format!("v1/cloudflare/sites/{}", part(id)),
            Feed::Studios => "v1/pictures".into(),
            Feed::Gallery => "v1/gallery".into(),
            Feed::Locals => "v1/local".into(),
            Feed::Setups => "v1/setups".into(),
            Feed::Usage { days } => format!("v1/usage?days={}", days.0),
            Feed::Vitals { machine } => format!("v1/control/machines/{}/vitals", part(machine)),
            Feed::Uses { machine } => format!("v1/control/machines/{}/uses", part(machine)),
            Feed::Trees { machine } => format!("v1/control/machines/{}/trees", part(machine)),
            Feed::Steward { project } => format!("v1/stewards/{}", part(project)),
            Feed::Pull { talk: key } => format!("{}/pull", talk(key)),
            Feed::Mail { talk: key } => format!("{}/mail", talk(key)),
        }
    }

    /// Seconds until it is asked for again where the service does not say by itself what is new, or did not answer.
    pub(crate) fn pause(&self) -> f64 {
        match self {
            Feed::Vitals { .. } => 2.0,
            Feed::Control | Feed::Talks | Feed::Trees { .. } | Feed::Automations => 4.0,
            Feed::Studios => 2.0,
            Feed::Steward { .. } | Feed::Mail { .. } => 4.0,
            Feed::Projects | Feed::Runs | Feed::Uses { .. } | Feed::Locals | Feed::Pull { .. } => 8.0,
            _ => 20.0,
        }
    }

    /// Worth showing at the next start. The others are only of this moment.
    pub(crate) fn lasts(&self) -> bool {
        !matches!(self, Feed::Lasting)
    }

    /// With the moment it is of, where it says so.
    pub(crate) fn told(&self, body: &[u8]) -> Result<(FeedAnswer, Option<Time>), Trouble> {
        fn one<Answer: serde::de::DeserializeOwned + Settle>(body: &[u8]) -> Result<Answer, Trouble> {
            let mut answer: Answer = read(body)?;
            answer.settle();
            Ok(answer)
        }
        fn all<Item: Settle>(mut items: Vec<Item>) -> Vec<Item> {
            items.iter_mut().for_each(Settle::settle);
            items
        }
        macro_rules! dated {
            ($kind:ident) => {{
                let answer: $kind = one(body)?;
                let at = answer.at;
                (FeedAnswer::$kind(answer), Some(at))
            }};
        }
        Ok(match self {
            // They come in parts, which `Core` puts together.
            Feed::Projects => return Err(Trouble::Mismatch),
            Feed::Runs => {
                let answer: RunsAnswer = read(body)?;
                (FeedAnswer::Runs(all(answer.runs)), Some(answer.at))
            }
            Feed::Results => {
                let answer: ResultsAnswer = read(body)?;
                (FeedAnswer::Results(all(answer.results)), Some(answer.at))
            }
            Feed::Control => dated!(Control),
            Feed::Lasting => dated!(Lasting),
            Feed::Talks => dated!(Talks),
            Feed::Automations => dated!(Automations),
            Feed::Helpers => {
                let answer: CiHelpers = read(body)?;
                let at = answer.at;
                (FeedAnswer::Helpers(answer), Some(at))
            }
            Feed::Runners => dated!(Runners),
            Feed::Releases => dated!(Releases),
            Feed::Websites => dated!(Websites),
            Feed::Cloudflare => dated!(Cloudflare),
            Feed::Steward { .. } => dated!(Steward),
            Feed::Providers => (FeedAnswer::Providers(all(read::<ProvidersAnswer>(body)?.providers)), None),
            Feed::Deployed => (FeedAnswer::Deployed(all(read::<DeployedAnswer>(body)?.places)), None),
            Feed::Studios => (FeedAnswer::Studios(read::<StudiosAnswer>(body)?.studios), None),
            Feed::Gallery => (FeedAnswer::Gallery(read::<GalleryAnswer>(body)?.works), None),
            Feed::Locals => (FeedAnswer::Locals(read::<LocalsAnswer>(body)?.machines), None),
            Feed::Setups => (FeedAnswer::Setups(read::<SetupsAnswer>(body)?.setups), None),
            Feed::Conventions => (FeedAnswer::Conventions(one(body)?), None),
            Feed::Kit => (FeedAnswer::Kit(one(body)?), None),
            Feed::CloudflareWorker { .. } => (FeedAnswer::CloudflareWorker(one(body)?), None),
            Feed::CloudflareSite { .. } => (FeedAnswer::CloudflareSite(one(body)?), None),
            Feed::Usage { .. } => (FeedAnswer::Usage(one(body)?), None),
            Feed::Vitals { .. } => (FeedAnswer::Vitals(one(body)?), None),
            Feed::Uses { .. } => (FeedAnswer::Uses(one(body)?), None),
            Feed::Pull { .. } => (FeedAnswer::Pull(one(body)?), None),
            Feed::Trees { .. } => (FeedAnswer::Trees(one(body)?), None),
            Feed::Mail { .. } => (FeedAnswer::Mail(read(body)?), None),
        })
    }
}

/// Seconds until it is asked for again after no answer came.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn feed_pause(feed: &Feed) -> f64 {
    feed.pause()
}
