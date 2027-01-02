use std::cmp::Ordering;
use std::collections::BTreeMap;

use crate::wire::basic::{Url, Whole};
use crate::wire::projects::{DevelopmentAlert, DevelopmentAlertSeverity};

/// A package with one known hole or several, for which one newer version is the remedy.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Hole {
    pub package: String,
    /// Of the worst one.
    pub severity: DevelopmentAlertSeverity,
    /// The version without any of them, or empty while one has no remedy.
    pub fixed: String,
    pub count: Whole,
    pub url: Url,
    pub ecosystem: String,
    pub is_pressing: bool,
}

fn weight(severity: DevelopmentAlertSeverity) -> u8 {
    match severity {
        DevelopmentAlertSeverity::Other => 0,
        DevelopmentAlertSeverity::Low => 1,
        DevelopmentAlertSeverity::Moderate => 2,
        DevelopmentAlertSeverity::High => 3,
        DevelopmentAlertSeverity::Critical => 4,
    }
}

/// The worst first.
pub(crate) fn holes(alerts: &[DevelopmentAlert]) -> Vec<Hole> {
    let mut packages: BTreeMap<String, Vec<&DevelopmentAlert>> = BTreeMap::new();
    for alert in alerts {
        packages.entry(alert.package.to_lowercase()).or_default().push(alert);
    }
    let mut holes: Vec<Hole> = packages
        .into_values()
        .filter_map(|alerts| {
            let worst = alerts.iter().rev().max_by_key(|alert| weight(alert.severity))?;
            let last = alerts.iter().map(|alert| alert.fixed.as_str()).max_by(|one, other| versions(one, other))?;
            let has_remedy = alerts.iter().all(|alert| !alert.fixed.is_empty());
            Some(Hole {
                package: worst.package.clone(),
                severity: worst.severity,
                fixed: if has_remedy { last.to_owned() } else { String::new() },
                count: Whole(alerts.len() as i64),
                url: worst.url.clone(),
                ecosystem: worst.ecosystem.clone(),
                is_pressing: weight(worst.severity) >= 3,
            })
        })
        .collect();
    holes.sort_by(|one, other| {
        weight(other.severity).cmp(&weight(one.severity)).then_with(|| one.package.cmp(&other.package))
    });
    holes
}

/// Numbers within the words count as numbers, so that `2.10` comes after `2.9`.
fn versions(one: &str, other: &str) -> Ordering {
    let parts = |text: &str| -> Vec<(u64, String)> {
        text.split(['.', '-', '+']).map(|part| (part.parse().unwrap_or(0), part.to_owned())).collect()
    };
    parts(one).cmp(&parts(other))
}
