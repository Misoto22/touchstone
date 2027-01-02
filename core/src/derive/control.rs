use super::Settle;
use super::activity::Activity;
use super::going::Going;
use crate::wire::control::{Control, Lasting, Trees, Uses, Vitals};

impl Settle for Control {
    fn settle(&mut self) {
        for job in &mut self.jobs {
            job.activity = Activity::of_job(job.kind);
        }
        let goes_on = self.jobs.iter().filter(|job| job.ok.is_none());
        self.going = goes_on.map(|job| Going::job(job, self.name(&job.target))).collect();
    }
}

impl Control {
    /// Of a machine or a simulator.
    fn name(&self, target: &str) -> String {
        let machine = self.machines.iter().find(|machine| machine.id == target).map(|machine| &machine.name);
        let simulator = || self.simulators.iter().find(|each| each.udid == target).map(|each| &each.name);
        machine.or_else(simulator).cloned().unwrap_or_default()
    }
}

impl Settle for Lasting {}
impl Settle for Trees {}
impl Settle for Uses {}
impl Settle for Vitals {}
impl Settle for crate::wire::automations::Automations {}
impl Settle for crate::wire::sessions::Talks {}
impl Settle for crate::wire::pulls::SessionPull {}
impl Settle for crate::wire::sessions::Steward {}
