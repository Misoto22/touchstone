use std::collections::HashMap;

use super::Settle;
use crate::wire::basic::Whole;
use crate::wire::models::{Provider, Usage, UsageRow};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum UsageMeasure {
    Tokens,
    Cost,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum UsageSide {
    Provider,
    Model,
    Project,
}

/// Of one provider, model or project, all days together.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct UsageSum {
    pub id: String,
    pub provider: String,
    pub tokens: Whole,
    /// In US dollars.
    pub cost: f64,
    /// By day, as in the calendar.
    pub day_tokens: Vec<f64>,
    pub day_costs: Vec<f64>,
}

/// What a page shows of it, whichever way it is asked.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct UsageSums {
    /// Every day of the period up to the last one told, those without any use included.
    pub calendar: Vec<String>,
    /// By tokens, the largest first.
    pub providers: Vec<UsageSum>,
    pub models: Vec<UsageSum>,
    pub projects: Vec<UsageSum>,
    pub tokens: Whole,
    pub cost: f64,
    /// Read anew, read from the cache, written to it, and answered.
    pub fresh: Whole,
    pub cached: Whole,
    pub written: Whole,
    pub out: Whole,
    /// The share of what was read that came from the cache.
    pub cached_share: Option<f64>,
}

impl Settle for Provider {}

impl UsageRow {
    fn tokens(&self) -> i64 {
        self.fresh.0 + self.cached.0 + self.written.0 + self.out.0
    }

    fn name(&self, side: UsageSide) -> &str {
        match side {
            UsageSide::Provider => &self.provider,
            UsageSide::Model => &self.model,
            UsageSide::Project => &self.project,
        }
    }
}

fn sums(rows: &[UsageRow], side: UsageSide, days: &HashMap<&str, usize>) -> Vec<UsageSum> {
    let mut all: HashMap<&str, UsageSum> = HashMap::new();
    for row in rows {
        let name = row.name(side);
        let sum = all.entry(name).or_insert_with(|| UsageSum {
            id: name.to_owned(),
            provider: row.provider.clone(),
            tokens: Whole(0),
            cost: 0.0,
            day_tokens: vec![0.0; days.len()],
            day_costs: vec![0.0; days.len()],
        });
        let (tokens, cost) = (row.tokens(), row.cost.unwrap_or(0.0));
        sum.tokens.0 += tokens;
        sum.cost += cost;
        if let Some(day) = days.get(row.day.as_str()) {
            sum.day_tokens[*day] += tokens as f64;
            sum.day_costs[*day] += cost;
        }
    }
    let mut all: Vec<UsageSum> = all.into_values().collect();
    all.sort_by(|one, other| other.tokens.cmp(&one.tokens).then_with(|| one.id.cmp(&other.id)));
    all
}

fn calendar(rows: &[UsageRow], days: i64) -> Vec<String> {
    let last = rows.iter().map(|row| row.day.as_str()).max().and_then(|day| day.parse::<jiff::civil::Date>().ok());
    let Some(last) = last else { return vec![] };
    (0..days)
        .rev()
        .filter_map(|ago| last.checked_sub(jiff::Span::new().days(ago)).ok())
        .map(|day| day.to_string())
        .collect()
}

impl Settle for Usage {
    fn settle(&mut self) {
        let calendar = calendar(&self.rows, self.days.0);
        let days: HashMap<&str, usize> = calendar.iter().enumerate().map(|(at, day)| (day.as_str(), at)).collect();
        let of = |side| sums(&self.rows, side, &days);
        let all = |part: fn(&UsageRow) -> i64| Whole(self.rows.iter().map(part).sum());
        let (fresh, cached, written) = (all(|row| row.fresh.0), all(|row| row.cached.0), all(|row| row.written.0));
        let read = fresh.0 + cached.0 + written.0;
        let sums = UsageSums {
            providers: of(UsageSide::Provider),
            models: of(UsageSide::Model),
            projects: of(UsageSide::Project),
            tokens: all(UsageRow::tokens),
            cost: self.rows.iter().filter_map(|row| row.cost).sum(),
            fresh,
            cached,
            written,
            out: all(|row| row.out.0),
            cached_share: (read > 0).then(|| cached.0 as f64 / read as f64),
            calendar: vec![],
        };
        self.sums = UsageSums { calendar, ..sums };
        self.is_empty = self.rows.is_empty();
        // They were only for the sums, and are many.
        self.rows = vec![];
    }
}
