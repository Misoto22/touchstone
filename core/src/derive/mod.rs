//! What follows from what the service says. It is worked out once, when an answer comes, and not each time a page is drawn.
pub mod activity;
pub mod agent;
pub mod chain;
pub mod ci;
pub mod cloudflare;
pub mod control;
pub mod going;
pub mod graph;
pub mod headline;
pub mod hole;
pub mod jobs;
pub mod kit;
pub mod matter;
pub mod need;
pub mod outlook;
pub mod project;
pub mod repository;
pub mod rules;
pub mod run;
pub mod runners;
pub mod store_app;
pub mod usage;
pub mod website;
pub mod workflow;

/// Fills in what follows from the rest.
pub trait Settle {
    fn settle(&mut self) {}
}

/// Turns a comparison of floating point numbers that are never NaN into an order.
pub(crate) fn order(one: f64, other: f64) -> std::cmp::Ordering {
    one.partial_cmp(&other).unwrap_or(std::cmp::Ordering::Equal)
}
