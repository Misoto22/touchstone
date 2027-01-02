use std::collections::{BTreeMap, BTreeSet};

use super::{Settle, order};
use crate::wire::basic::Time;
use crate::wire::cloudflare::{
    Cloudflare, CloudflareBill, CloudflareCount, CloudflareDay, CloudflareMeter, CloudflareSite, CloudflareSiteMore,
    CloudflareStore, CloudflareWorker, CloudflareWorkerMore,
};
use crate::wire::outside::Deployed;

const DAY: f64 = 86_400.0;
/// Fewer failures than that say nothing.
const FAILURES: f64 = 10.0;
/// Of all answers, from where it is called failing, and from where it is worth saying that it got worse, by how much.
const FAILING: f64 = 0.05;
const WORSE: (f64, f64) = (0.01, 3.0);
/// Days before the end of a certificate. Cloudflare renews them a month ahead, so then something keeps it from that.
const CERTIFICATE: f64 = 14.0;
/// Days without a deployment, and dollars, from where somebody may have forgotten a Worker.
const FORGOTTEN: (f64, f64) = (180.0, 0.5);
/// Of what is included, less is not worth a word.
const SMALL: f64 = 0.01;
/// Products with a colour of their own in the chart. The others are one together.
const SHOWN: [&str; 5] = ["workers", "r2", "containers", "kv", "durable-objects"];

/// How one is, the worst first.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Default)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum CloudflareStanding {
    /// Its name does not lead to Cloudflare, or its certificate is not good.
    Broken,
    Failing,
    Worse,
    /// It works, and something about it wants to be looked at.
    Noted,
    #[default]
    Calm,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum CloudflareAlertKind {
    /// The name of a site does not lead to Cloudflare.
    Astray,
    Certificate,
    SiteFailing,
    WorkerFailing,
    WorkerWorse,
    /// More will be used than is included.
    Passes,
    CertificateEnds,
    /// A name leads to one that does not exist.
    Dangling,
    Forgotten,
}

/// One thing that needs a look.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareAlert {
    pub kind: CloudflareAlertKind,
    /// Of the Worker, the site or the meter.
    pub target: String,
    /// What it is called. Of a meter that is the account it is in.
    pub name: String,
    pub project: String,
    /// Of its answers, those that failed.
    pub rate: f64,
    /// When it will be, or since when it is so.
    pub at: Option<Time>,
    /// In dollars.
    pub cost: f64,
}

/// One product over the days of a period. Without a name it is all the small ones.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareSeries {
    pub product: String,
    pub values: Vec<f64>,
}

/// What one project has at Cloudflare, over all its Workers and what only they use.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareProject {
    pub name: String,
    /// In dollars above the plans, by the end of the period.
    pub cost: f64,
    /// Its part of what is included, the largest first. What is next to nothing is left out.
    pub uses: Vec<CloudflareUse>,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CloudflareUse {
    /// The id of the meter, and the account it is in.
    pub meter: String,
    pub account: String,
    pub unit: String,
    pub used: f64,
    /// Of what is included for all projects together, by the end of the period or on the fullest day.
    pub share: f64,
    /// All of them together use more than is included.
    pub is_beyond: bool,
}

impl Settle for Deployed {}

impl Settle for Cloudflare {
    fn settle(&mut self) {
        let mut alerts = Vec::new();
        for bill in self.bills.iter_mut().flatten() {
            bill.settle(&mut alerts);
        }
        if let Some(workers) = &mut self.workers {
            workers.iter_mut().for_each(|worker| worker.settle(self.at, &mut alerts));
            let busy = |worker: &CloudflareWorker| worker.now.as_ref().map_or(0.0, |now| now.requests);
            workers.sort_by(|a, b| {
                a.standing.cmp(&b.standing).then(order(busy(b), busy(a))).then_with(|| a.name.cmp(&b.name))
            });
        }
        if let Some(sites) = &mut self.sites {
            sites.iter_mut().for_each(|site| site.settle(self.at, &mut alerts));
            let busy = |site: &CloudflareSite| site.now.as_ref().map_or(0.0, |now| now.requests);
            sites.sort_by(|a, b| {
                a.standing.cmp(&b.standing).then(order(busy(b), busy(a))).then_with(|| a.name.cmp(&b.name))
            });
        }
        if let Some(stores) = &mut self.stores {
            stores.iter_mut().for_each(CloudflareStore::settle);
            stores.sort_by(|a, b| {
                order(b.cost, a.cost)
                    .then(order(b.size.unwrap_or(0.0), a.size.unwrap_or(0.0)))
                    .then(order(b.operations.unwrap_or(0.0), a.operations.unwrap_or(0.0)))
            });
        }
        alerts.sort_by(|a, b| a.kind.cmp(&b.kind).then(order(b.rate, a.rate)).then(order(b.cost, a.cost)));
        self.alerts = alerts;
        self.projects = self.by_project();
    }
}

impl Cloudflare {
    fn by_project(&self) -> Vec<CloudflareProject> {
        let workers = self.workers.iter().flatten().filter(|worker| !worker.project.is_empty());
        let mut owned: BTreeMap<&str, BTreeSet<&str>> = BTreeMap::new();
        for worker in workers {
            owned.entry(&worker.project).or_default().insert(&worker.name);
        }
        owned
            .into_iter()
            .map(|(name, workers)| {
                // What another project uses as well is nobody's own. Containers do not say whose they are.
                let stores: BTreeSet<&str> = (self.stores.iter().flatten())
                    .filter(|store| !store.users.is_empty())
                    .filter(|store| store.users.iter().all(|user| workers.contains(user.as_str())))
                    .map(|store| store.id.as_str())
                    .collect();
                let (mut cost, mut uses) = (0.0, Vec::new());
                for (bill, meter) in
                    self.bills.iter().flatten().flat_map(|bill| bill.meters.iter().map(move |it| (bill, it)))
                {
                    let own = if meter.product == "workers" { &workers } else { &stores };
                    let parts = meter.parts.iter().filter(|part| own.contains(part.id.as_str()));
                    let (used, paid) = parts.fold((0.0, 0.0), |sum, part| (sum.0 + part.used, sum.1 + part.cost));
                    cost += paid;
                    let whole = meter.share.unwrap_or(0.0);
                    let share = if meter.used > 0.0 { whole * used / meter.used } else { 0.0 };
                    if share >= SMALL {
                        let (meter, unit, account) = (meter.id.clone(), meter.unit.clone(), bill.account.clone());
                        uses.push(CloudflareUse { meter, account, unit, used, share, is_beyond: whole > 1.0 });
                    }
                }
                uses.sort_by(|a, b| order(b.share, a.share));
                CloudflareProject { name: name.into(), cost, uses }
            })
            .collect()
    }
}

impl CloudflareBill {
    fn settle(&mut self, alerts: &mut Vec<CloudflareAlert>) {
        for meter in &mut self.meters {
            let fullest = meter.days.iter().map(|day| day.used).reduce(f64::max).unwrap_or(meter.used);
            let used = if meter.daily { fullest } else { meter.expected };
            meter.share = (meter.included > 0.0).then(|| used / meter.included);
            if let Some(at) = meter.passes {
                alerts.push(CloudflareAlert {
                    kind: CloudflareAlertKind::Passes,
                    target: meter.id.clone(),
                    name: self.account.clone(),
                    project: String::new(),
                    rate: 0.0,
                    at: Some(at),
                    cost: meter.cost.unwrap_or(0.0),
                });
            }
        }
        self.meters.sort_by(|a, b| {
            let (one, other) = (a.cost.unwrap_or(0.0), b.cost.unwrap_or(0.0));
            order(other, one).then(order(b.share.unwrap_or(-1.0), a.share.unwrap_or(-1.0)))
        });
        self.days = days(&self.meters, self.begins);
        self.money = series(&self.meters, &self.days, |_| true, |day| day.cost);
        self.requests = series(&self.meters, &self.days, |meter| meter.unit == "requests", |day| day.used);
    }
}

/// Every day from the first of the period to the last that any of them knows, so that none is missing in between.
fn days(meters: &[CloudflareMeter], begins: Time) -> Vec<String> {
    let Some(last) = meters.iter().flat_map(|meter| &meter.days).map(|day| &day.day).max() else { return Vec::new() };
    let Ok(first) = jiff::Timestamp::from_second(begins.0 as i64) else { return Vec::new() };
    let first = jiff::tz::Offset::UTC.to_datetime(first).date();
    first.series(jiff::Span::new().days(1)).map(|day| day.to_string()).take_while(|day| day <= last).collect()
}

fn series(
    meters: &[CloudflareMeter],
    days: &[String],
    counts: impl Fn(&CloudflareMeter) -> bool,
    of: impl Fn(&CloudflareDay) -> f64,
) -> Vec<CloudflareSeries> {
    let places: BTreeMap<&str, usize> = days.iter().enumerate().map(|(place, day)| (day.as_str(), place)).collect();
    let mut found: Vec<CloudflareSeries> = SHOWN
        .iter()
        .chain(&[""])
        .map(|product| CloudflareSeries { product: (*product).into(), values: vec![0.0; days.len()] })
        .collect();
    for meter in meters.iter().filter(|meter| counts(meter)) {
        let place = SHOWN.iter().position(|product| *product == meter.product).unwrap_or(SHOWN.len());
        for day in &meter.days {
            if let Some(at) = places.get(day.day.as_str()) {
                found[place].values[*at] += of(day);
            }
        }
    }
    found.retain(|one| one.values.iter().any(|value| *value > 0.0));
    found
}

impl CloudflareCount {
    fn settle(&mut self) {
        self.rate = if self.requests > 0.0 { self.errors / self.requests } else { 0.0 };
    }

    fn fails(&self) -> bool {
        self.errors >= FAILURES && self.rate >= FAILING
    }

    fn is_worse_than(&self, before: &CloudflareCount) -> bool {
        self.errors >= FAILURES && self.rate >= WORSE.0 && self.rate >= before.rate * WORSE.1
    }
}

impl CloudflareWorker {
    fn settle(&mut self, at: Time, alerts: &mut Vec<CloudflareAlert>) {
        self.now.iter_mut().chain(&mut self.before).for_each(CloudflareCount::settle);
        let now = self.now.clone().unwrap_or_default();
        let is_worse = self.before.as_ref().is_some_and(|before| now.is_worse_than(before));
        let is_forgotten = at.since(self.at) > FORGOTTEN.0 * DAY && self.cost >= FORGOTTEN.1;
        let (standing, kind) = if now.fails() {
            (CloudflareStanding::Failing, CloudflareAlertKind::WorkerFailing)
        } else if is_worse {
            (CloudflareStanding::Worse, CloudflareAlertKind::WorkerWorse)
        } else if is_forgotten {
            (CloudflareStanding::Noted, CloudflareAlertKind::Forgotten)
        } else {
            return;
        };
        self.standing = standing;
        alerts.push(CloudflareAlert {
            kind,
            target: self.id.clone(),
            name: self.name.clone(),
            project: self.project.clone(),
            rate: now.rate,
            at: Some(self.at),
            cost: self.cost,
        });
    }
}

impl CloudflareSite {
    fn settle(&mut self, at: Time, alerts: &mut Vec<CloudflareAlert>) {
        self.now.iter_mut().chain(&mut self.before).for_each(CloudflareCount::settle);
        let now = self.now.clone().unwrap_or_default();
        let ends = self.look.as_ref().and_then(|look| look.certificate_ends);
        let is = |kind, standing, is_so: bool, when| is_so.then_some((kind, standing, when));
        let found = [
            is(CloudflareAlertKind::Astray, CloudflareStanding::Broken, self.status != "active", None),
            is(
                CloudflareAlertKind::Certificate,
                CloudflareStanding::Broken,
                self.look.as_ref().is_some_and(|look| !look.certificate_problem.is_empty()),
                None,
            ),
            is(CloudflareAlertKind::SiteFailing, CloudflareStanding::Failing, now.fails(), None),
            is(
                CloudflareAlertKind::CertificateEnds,
                CloudflareStanding::Worse,
                ends.is_some_and(|ends| ends.since(at) < CERTIFICATE * DAY),
                ends,
            ),
            is(
                CloudflareAlertKind::Dangling,
                CloudflareStanding::Noted,
                self.look.as_ref().is_some_and(|look| !look.dangling.is_empty()),
                None,
            ),
        ];
        for (kind, standing, when) in found.into_iter().flatten() {
            self.standing = self.standing.min(standing);
            alerts.push(CloudflareAlert {
                kind,
                target: self.id.clone(),
                name: self.name.clone(),
                project: self.project.clone(),
                rate: if kind == CloudflareAlertKind::SiteFailing { now.rate } else { 0.0 },
                at: when,
                cost: 0.0,
            });
        }
    }
}

impl CloudflareStore {
    fn settle(&mut self) {
        self.growth = match self.sizes.as_slice() {
            [first, .., last] => Some(last - first),
            _ => None,
        };
    }
}

impl Settle for CloudflareWorkerMore {
    fn settle(&mut self) {
        let Some(running) = self.deploys.first().map(|deploy| (deploy.version.clone(), deploy.is_split)) else {
            return;
        };
        let mut seen = vec![running.0];
        for deploy in &mut self.deploys {
            // Each version once, where it ran last.
            let is_new = !seen.contains(&deploy.version);
            deploy.can_return = is_new && !running.1;
            if is_new {
                seen.push(deploy.version.clone());
            }
        }
    }
}

impl Settle for CloudflareSiteMore {}
