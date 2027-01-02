use serde::{Deserialize, Serialize};

use super::basic::{Time, Whole};
use crate::derive::store_app::StoreAppStop;
use crate::derive::website::WebsitePoint;

/// One project in one environment: what runs there since when, and whether it answers.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Deployed {
    pub project: String,
    pub repository: String,
    pub environment: String,
    /// Which of several that one repository makes, or empty.
    pub service: String,
    /// One of the owner's machines, or empty.
    pub machine: String,
    /// Who runs it: `vercel`, `cloudflare`, `github`, `pypi`. Empty where nobody says.
    pub host: String,
    pub url: String,
    /// Empty where only the commit is known.
    pub version: String,
    pub commit: String,
    pub at: Time,
    /// How the last try went. What runs is the one before, where that failed.
    pub state: DeployedState,
    pub health: DeployedHealth,
    pub milliseconds: Option<Whole>,
    pub asked: Option<Time>,
    /// Why it does not answer: `dns`, `tls`, `timeout`, `refused`, or the number that HTTP gave.
    pub fault: String,
    pub log: String,
    pub services: Vec<DeployedService>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum DeployedState {
    Live,
    Failed,
    Deploying,
    Stopped,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum DeployedHealth {
    Up,
    Slow,
    Down,
    Unknown,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DeployedService {
    pub name: String,
    pub is_running: bool,
    pub status: String,
    pub image: String,
    pub health: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DeployedAnswer {
    pub places: Vec<Deployed>,
}

/// An app in Apple's stores, and how far its next version is.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StoreApp {
    pub id: String,
    pub name: String,
    pub bundle: String,
    /// Empty where nobody knows.
    pub project: String,
    /// The newest of each platform: what people can get, and what comes after it.
    pub live: Vec<StoreAppVersion>,
    pub coming: Vec<StoreAppVersion>,
    pub builds: Vec<StoreAppBuild>,
    pub groups: Vec<StoreAppGroup>,
    /// Nil before the first answer.
    pub asked: Option<Time>,
    pub problem: String,
    /// From the computer it was built on to the people who use it.
    #[serde(skip)]
    pub way: Vec<StoreAppStop>,
    /// What is worth saying first.
    #[serde(skip)]
    pub headline: Option<StoreAppStop>,
    /// Something only its owner can do.
    #[serde(skip)]
    pub needs_owner: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StoreAppVersion {
    pub version: String,
    pub platform: String,
    /// As Apple writes it, such as `WAITING_FOR_REVIEW`.
    pub state: String,
    /// How it goes out once it is approved: `MANUAL`, `AFTER_APPROVAL` or `SCHEDULED`.
    pub release: String,
    pub submitted: Option<Time>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StoreAppBuild {
    pub number: String,
    pub version: String,
    pub platform: String,
    pub uploaded: Option<Time>,
    pub expires: Option<Time>,
    pub is_expired: bool,
    pub processing: String,
    /// For the team, and for everyone else who was invited.
    pub internal: String,
    pub external: String,
    pub submitted: Option<Time>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StoreAppGroup {
    pub name: String,
    pub is_internal: bool,
    /// Anybody can join with it. Empty where there is none.
    pub link: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Releases {
    pub at: Time,
    pub access: ReleasesAccess,
    pub apps: Vec<StoreApp>,
    pub problem: String,
    /// The first answer about something is still on its way.
    #[serde(skip)]
    pub is_asking: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum ReleasesAccess {
    Ready,
    Off,
    Asking,
    Absent,
    SignedOut,
    #[default]
    #[serde(other)]
    Other,
}

/// Says which project an app or a website belongs to.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Belonging {
    pub kind: BelongingKind,
    pub id: String,
    /// Empty: found by itself. `-`: not shown.
    pub project: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum BelongingKind {
    App,
    Site,
}

/// A website: who can read it, and how it is found.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Website {
    pub host: String,
    pub project: String,
    /// As Search Console names it. Empty where the account may not read it.
    pub property: String,
    pub readable: Option<WebsiteReadable>,
    pub found: Option<WebsiteFound>,
    pub asked: Option<Time>,
    pub problem: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct WebsiteCount {
    pub clicks: Whole,
    pub impressions: Whole,
    /// The mean place among the results, 1 being the first. Nil where Google gives none.
    pub position: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct WebsiteDay {
    /// Such as `2027-01-31`.
    pub day: String,
    pub clicks: Whole,
    pub impressions: Whole,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct WebsiteTop {
    pub name: String,
    pub now: WebsiteCount,
    pub before: WebsiteCount,
}

/// Four weeks, against the four before them.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct WebsiteSeen {
    pub now: WebsiteCount,
    pub before: WebsiteCount,
    pub days: Vec<WebsiteDay>,
    pub pages: Vec<WebsiteTop>,
    pub searches: Vec<WebsiteTop>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct WebsiteSitemap {
    pub path: String,
    pub errors: Whole,
    pub warnings: Whole,
    pub is_pending: bool,
    pub read: Option<Time>,
    pub pages: Whole,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct WebsiteFound {
    /// The last day that Google has counted.
    pub through: Option<String>,
    /// Among the links, and in what Google's AI answers.
    pub results: WebsiteSeen,
    pub answers: WebsiteSeen,
    pub sitemaps: Vec<WebsiteSitemap>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct WebsiteReadable {
    pub readers: Vec<WebsiteReadableReader>,
    pub has_sitemap: bool,
    pub has_llms: bool,
    /// What its first page says of itself for machines, such as `Organization`.
    pub structured: Vec<String>,
    pub has_description: bool,
    /// It asks not to be found.
    pub is_hidden: bool,
    /// What a search engine or a model looks for, and is there.
    #[serde(skip)]
    pub points: Vec<WebsitePoint>,
    /// How much of what is looked for is there.
    #[serde(skip)]
    pub share: f64,
    /// It cannot be found as it is.
    #[serde(skip)]
    pub is_shut: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct WebsiteReadableReader {
    pub name: String,
    pub agent: String,
    pub may: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Websites {
    pub at: Time,
    pub access: WebsitesAccess,
    pub sites: Vec<Website>,
    pub problem: String,
    /// The first answer about something is still on its way.
    #[serde(skip)]
    pub is_asking: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum WebsitesAccess {
    Ready,
    Off,
    Absent,
    Refused,
    #[default]
    #[serde(other)]
    Other,
}
