use super::Settle;
use crate::wire::basic::Time;
use crate::wire::outside::{Releases, ReleasesAccess, StoreApp, StoreAppBuild};

/// The way of a version, from the computer it was built on to the people who use it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum StoreAppStation {
    Build,
    Team,
    Testers,
    Review,
    Store,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum StoreAppStanding {
    #[default]
    None,
    Waiting,
    Going,
    Done,
    Failed,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StoreAppStop {
    pub station: StoreAppStation,
    pub standing: StoreAppStanding,
    /// Apple's word for it. Empty where it has not come there.
    pub state: String,
    pub version: String,
    pub at: Option<Time>,
}

/// What Apple waits for the owner to do.
const OWNERS: [&str; 4] =
    ["PENDING_DEVELOPER_RELEASE", "MISSING_EXPORT_COMPLIANCE", "WAITING_FOR_EXPORT_COMPLIANCE", "READY_FOR_REVIEW"];

impl StoreAppStanding {
    fn of(state: &str) -> StoreAppStanding {
        match state {
            "" | "READY_FOR_BETA_SUBMISSION" | "PREPARE_FOR_SUBMISSION" => Self::None,
            "VALID" | "IN_BETA_TESTING" | "BETA_APPROVED" | "READY_FOR_DISTRIBUTION" | "APPROVED" => Self::Done,
            "REJECTED"
            | "METADATA_REJECTED"
            | "INVALID_BINARY"
            | "DEVELOPER_REJECTED"
            | "BETA_REJECTED"
            | "NOT_APPROVED"
            | "PROCESSING_EXCEPTION"
            | "FAILED"
            | "INVALID"
            | "EXPIRED" => Self::Failed,
            "PROCESSING"
            | "IN_REVIEW"
            | "IN_BETA_REVIEW"
            | "ACCEPTED"
            | "PROCESSING_FOR_DISTRIBUTION"
            | "PENDING_APPLE_RELEASE"
            | "IN_EXPORT_COMPLIANCE_REVIEW" => Self::Going,
            // Waits for somebody: Apple, or the owner.
            _ => Self::Waiting,
        }
    }
}

impl StoreAppStop {
    fn none(station: StoreAppStation) -> Self {
        Self { station, standing: StoreAppStanding::None, state: String::new(), version: String::new(), at: None }
    }

    fn new(station: StoreAppStation, state: &str, version: String, at: Option<Time>) -> Self {
        Self { station, standing: StoreAppStanding::of(state), state: state.to_owned(), version, at }
    }
}

fn label(build: &StoreAppBuild) -> String {
    if build.version.is_empty() {
        format!("({})", build.number)
    } else {
        format!("{} ({})", build.version, build.number)
    }
}

impl StoreApp {
    fn settle(&mut self) {
        self.way = vec![
            self.built(),
            self.tested(StoreAppStation::Team, |build| &build.internal),
            self.tested(StoreAppStation::Testers, |build| &build.external),
            self.reviewed(),
            match self.live.first() {
                Some(live) => StoreAppStop {
                    standing: StoreAppStanding::Done,
                    ..StoreAppStop::new(StoreAppStation::Store, &live.state, live.version.clone(), None)
                },
                None => StoreAppStop::none(StoreAppStation::Store),
            },
        ];
        // What went wrong, then what goes on, then how far it came.
        let said =
            [StoreAppStanding::Failed, StoreAppStanding::Going, StoreAppStanding::Waiting, StoreAppStanding::Done];
        self.headline =
            said.iter().find_map(|standing| self.way.iter().rev().find(|stop| stop.standing == *standing)).cloned();
        self.needs_owner = self
            .way
            .iter()
            .any(|stop| stop.standing == StoreAppStanding::Failed || OWNERS.contains(&stop.state.as_str()));
    }

    fn built(&self) -> StoreAppStop {
        let station = StoreAppStation::Build;
        let Some(newest) = self.builds.iter().find(|build| !build.is_expired).or(self.builds.first()) else {
            return StoreAppStop::none(station);
        };
        let state = if newest.is_expired { "EXPIRED" } else { &newest.processing };
        StoreAppStop::new(station, state, label(newest), newest.uploaded)
    }

    /// The newest build that is in the hands of somebody there, or else how far the newest one is.
    fn tested(&self, station: StoreAppStation, state: fn(&StoreAppBuild) -> &String) -> StoreAppStop {
        let known = || self.builds.iter().filter(|build| !build.is_expired && !state(build).is_empty());
        match known().find(|build| state(build) == "IN_BETA_TESTING").or_else(|| known().next()) {
            Some(build) => StoreAppStop::new(station, state(build), label(build), build.submitted),
            None => StoreAppStop::none(station),
        }
    }

    fn reviewed(&self) -> StoreAppStop {
        let station = StoreAppStation::Review;
        match (self.coming.first(), self.live.first()) {
            (Some(next), _) => StoreAppStop::new(station, &next.state, next.version.clone(), next.submitted),
            (None, Some(live)) => StoreAppStop::new(station, "APPROVED", live.version.clone(), None),
            (None, None) => StoreAppStop::none(station),
        }
    }
}

impl Settle for Releases {
    fn settle(&mut self) {
        self.apps.iter_mut().for_each(StoreApp::settle);
        let asks = |app: &StoreApp| app.asked.is_none() && app.problem.is_empty();
        self.is_asking = self.access == ReleasesAccess::Asking
            || (self.access == ReleasesAccess::Ready && self.apps.iter().any(asks));
    }
}
