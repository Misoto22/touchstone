use serde::{Deserialize, Serialize};

use super::basic::Time;
use crate::derive::cloudflare::{CloudflareAlert, CloudflareProject, CloudflareSeries, CloudflareStanding};

/// All that is at Cloudflare. What is nil was not read yet.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Cloudflare {
    pub at: Time,
    pub is_on: bool,
    pub bills: Option<Vec<CloudflareBill>>,
    /// What needs its owner comes first, and then what is used most.
    pub workers: Option<Vec<CloudflareWorker>>,
    pub stores: Option<Vec<CloudflareStore>>,
    pub sites: Option<Vec<CloudflareSite>>,
    /// Parts of this that the login may not read: `workers`, `sites`, `costs`.
    pub withheld: Vec<String>,
    pub problem: String,
    /// What needs a look, the most pressing first.
    #[serde(skip)]
    pub alerts: Vec<CloudflareAlert>,
    /// Those that have a Worker, by their names.
    #[serde(skip)]
    pub projects: Vec<CloudflareProject>,
}

/// What is used in the billing period, what is included, and about what it costs.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareBill {
    pub account: String,
    pub begins: Time,
    pub ends: Time,
    /// What this period comes to, what of it is above the plans, and how far it is by now. What is paid by the year is
    /// not in it.
    pub total: f64,
    pub extra: f64,
    pub spent: f64,
    /// Nil until one period was seen to its end.
    pub before: Option<CloudflarePast>,
    pub plans: Vec<CloudflarePlan>,
    /// What costs most comes first, and then what is nearest to its end.
    pub meters: Vec<CloudflareMeter>,
    /// Meters that did not answer this time.
    pub unread: Vec<String>,
    /// From the first day of the period to the last one with a figure.
    #[serde(skip)]
    pub days: Vec<String>,
    /// By product, on each of those days: dollars above the plans, and how often something was asked.
    #[serde(skip)]
    pub money: Vec<CloudflareSeries>,
    #[serde(skip)]
    pub requests: Vec<CloudflareSeries>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflarePast {
    pub begins: Time,
    pub ends: Time,
    pub total: f64,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflarePlan {
    pub name: String,
    /// The domain it is for. Empty: the whole account.
    pub domain: String,
    pub price: f64,
    pub currency: String,
    pub every: String,
    pub renews: Option<Time>,
    pub ends: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareMeter {
    pub id: String,
    pub product: String,
    pub unit: String,
    pub used: f64,
    /// What it comes to by the end of the period if it goes on like this.
    pub expected: f64,
    pub included: f64,
    /// The included amount is for each day.
    pub daily: bool,
    /// In dollars, above what is included, by the end of the period. Nil: nobody can say.
    pub cost: Option<f64>,
    /// When the included amount is used up, where that is before the period ends.
    pub passes: Option<Time>,
    /// The first day there are figures of, where that is later than the period began.
    pub since: Option<String>,
    pub parts: Vec<CloudflarePart>,
    pub days: Vec<CloudflareDay>,
    /// Of what is included, by the end of the period or on the fullest day.
    #[serde(skip)]
    pub share: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflarePart {
    /// Of a Worker its name, of the others the id of their `CloudflareStore`.
    pub id: String,
    /// Empty: it is not there any more.
    pub name: String,
    pub used: f64,
    pub cost: f64,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareDay {
    pub day: String,
    pub used: f64,
    pub cost: f64,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareWorker {
    pub id: String,
    pub name: String,
    /// Empty where nobody knows.
    pub project: String,
    /// `production`, `staging`, `preview` and so on.
    pub environment: String,
    /// When it was last deployed.
    pub at: Time,
    pub domains: Vec<String>,
    /// In dollars, by the end of the period.
    pub cost: f64,
    /// Microseconds of the processor that half of the requests stayed under, and 99 of 100.
    pub middle: Option<f64>,
    pub high: Option<f64>,
    /// The last 24 hours, and the 24 before them. Nil until they were read.
    pub now: Option<CloudflareCount>,
    pub before: Option<CloudflareCount>,
    /// Requests in each of the last 24 hours.
    pub line: Vec<f64>,
    #[serde(skip)]
    pub standing: CloudflareStanding,
}

/// What came in, and how it was answered.
#[derive(Debug, Clone, PartialEq, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareCount {
    pub requests: f64,
    pub errors: f64,
    /// Of a site: answered without its origin, in bytes, and stopped before they got in.
    #[serde(default)]
    pub edge: f64,
    #[serde(default)]
    pub bytes: f64,
    #[serde(default)]
    pub stopped: f64,
    /// Of the requests, those that failed.
    #[serde(skip)]
    pub rate: f64,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareStore {
    pub kind: CloudflareKind,
    pub id: String,
    pub name: String,
    pub account: String,
    /// Workers that use it, by their names.
    pub users: Vec<String>,
    /// In bytes. Nil: nobody says.
    pub size: Option<f64>,
    /// The same on each day of the period, the oldest first.
    pub sizes: Vec<f64>,
    /// Of the period. Of a database the rows, of the others how often it was asked.
    pub reads: Option<f64>,
    pub writes: Option<f64>,
    /// Where it is not told apart which it was.
    pub operations: Option<f64>,
    /// In dollars, by the end of the period.
    pub cost: f64,
    /// By how much it is larger than on the first day.
    #[serde(skip)]
    pub growth: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum CloudflareKind {
    R2,
    D1,
    Kv,
    Objects,
    Queue,
    Service,
    Variable,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareSite {
    pub id: String,
    pub name: String,
    pub project: String,
    pub plan: String,
    /// `active` once its name leads to Cloudflare.
    pub status: String,
    pub is_paused: bool,
    /// What was seen of it from outside. Nil until somebody looked.
    pub look: Option<CloudflareLook>,
    pub now: Option<CloudflareCount>,
    pub before: Option<CloudflareCount>,
    pub line: Vec<f64>,
    #[serde(skip)]
    pub standing: CloudflareStanding,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareLook {
    pub certificate_ends: Option<Time>,
    pub certificate_problem: String,
    /// Names that lead to one that does not exist.
    pub dangling: Vec<String>,
}

/// An hour or a day.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflarePoint {
    pub at: Time,
    pub requests: f64,
    pub errors: f64,
    pub middle: Option<f64>,
    pub high: Option<f64>,
    pub edge: f64,
    pub bytes: f64,
    pub stopped: f64,
}

/// What the page of one Worker shows besides what the list has.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareWorkerMore {
    pub id: String,
    /// Its versions, bindings and errors were read.
    pub is_known: bool,
    pub problem: String,
    pub hours: Vec<CloudflarePoint>,
    pub days: Vec<CloudflarePoint>,
    /// The newest first, which is what runs.
    pub deploys: Vec<CloudflareDeploy>,
    pub bindings: Vec<CloudflareBinding>,
    /// Of seven days. Nil: they cannot be read.
    pub issues: Option<Vec<CloudflareIssue>>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareDeploy {
    pub version: String,
    pub number: Option<i64>,
    pub at: Time,
    pub by: String,
    pub source: String,
    pub note: String,
    pub is_split: bool,
    /// Another one runs now, and this one can take its place again.
    #[serde(skip)]
    pub can_return: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareBinding {
    pub name: String,
    pub kind: CloudflareKind,
    /// The id of a `CloudflareStore` or the name of a Worker, and how its owner calls it.
    pub to: String,
    pub leads_to: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareIssue {
    pub id: String,
    pub title: String,
    pub count: i64,
    pub last: Time,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareSiteMore {
    pub id: String,
    pub hours: Vec<CloudflarePoint>,
    pub days: Vec<CloudflarePoint>,
}
