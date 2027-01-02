use super::order;
use crate::wire::basic::{Time, Whole};
use crate::wire::projects::CiJob;

/// How many ran at the same time, at most.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn jobs_at_once(jobs: &[CiJob], now: Time) -> Whole {
    let mut edges: Vec<(f64, i64)> = Vec::with_capacity(jobs.len() * 2);
    for job in jobs {
        if let Some(started) = job.started {
            edges.push((started.0, 1));
            edges.push((job.finished.unwrap_or(now).0.max(started.0), -1));
        }
    }
    // One that begins the moment another ends did not run beside it.
    edges.sort_by(|one, other| order(one.0, other.0).then(one.1.cmp(&other.1)));
    let (mut at_once, mut most) = (0, 0);
    for (_, change) in edges {
        at_once += change;
        most = most.max(at_once);
    }
    Whole(most)
}
