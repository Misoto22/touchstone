use serde::{Deserialize, Serialize};

use super::basic::{Time, Whole};
use crate::derive::usage::UsageSums;

/// Who sells the models that agents run on: what is left of its subscription, and what can be chosen there.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Provider {
    pub id: String,
    pub name: String,
    /// Why it cannot be used or does not say, or empty.
    pub problem: String,
    pub plan: String,
    /// When it said so.
    pub at: Option<Time>,
    pub accounts: Vec<ProviderAccount>,
    pub windows: Vec<ProviderWindow>,
    pub models: Vec<ProviderModel>,
    /// How it stands on each of the machines.
    pub environments: Option<Vec<ProviderThere>>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ProviderAccount {
    pub id: String,
    pub name: String,
    pub is_on: bool,
    /// Why nothing newer is known of it, or empty.
    #[serde(default)]
    pub problem: String,
    #[serde(default)]
    pub plan: String,
    pub is_signed_in: Option<bool>,
    #[serde(default)]
    pub windows: Vec<ProviderWindow>,
}

/// How much may be used until it starts anew.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ProviderWindow {
    pub name: String,
    /// From 0 to 1.
    pub used: f64,
    pub resets: Option<Time>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ProviderModel {
    pub name: String,
    pub title: String,
    /// From the least to the most. Empty where it cannot be chosen.
    pub efforts: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ProviderThere {
    pub machine: String,
    pub name: String,
    /// The login that works there, and what its owner calls it, or empty.
    pub account: Option<String>,
    pub account_name: Option<String>,
    pub problem: String,
    pub at: Option<Time>,
    pub plan: String,
    /// Nil until the machine has said so.
    pub is_installed: Option<bool>,
    pub is_signed_in: Option<bool>,
    pub windows: Vec<ProviderWindow>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ProvidersAnswer {
    pub providers: Vec<Provider>,
}

/// Which model works, and how hard it thinks. An empty word leaves it to the provider.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Choice {
    pub provider: String,
    pub name: String,
    pub effort: String,
}

/// Who works in a repository, by what there is to do.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Staff {
    pub author: Option<Choice>,
    pub reviewer: Option<Choice>,
    pub scout: Option<Choice>,
    pub spare: Option<Choice>,
    /// The roles that were given from the app. The others are as the project's own settings say.
    pub chosen: Option<Vec<String>>,
}

/// What the models have read and written on the computer, and what their makers' APIs would ask for it.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Usage {
    pub days: Whole,
    /// The day the prices are of.
    pub as_of: String,
    /// More is being read from the records of the sessions.
    pub is_reading: bool,
    /// The first day there is a record of.
    pub since: Option<String>,
    pub rows: Vec<UsageRow>,
    pub efforts: Vec<UsageEffort>,
    /// By day, provider, model and project.
    #[serde(skip)]
    pub sums: UsageSums,
    /// Nothing was used.
    #[serde(skip)]
    pub is_empty: bool,
}

/// One model in one project on one day.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct UsageRow {
    /// Such as `2027-01-31`.
    pub day: String,
    pub provider: String,
    pub model: String,
    pub project: String,
    pub messages: Whole,
    /// Tokens: read anew, read from the cache, written to it, and answered.
    pub fresh: Whole,
    pub cached: Whole,
    pub written: Whole,
    pub out: Whole,
    /// In US dollars. Nil where no price is known.
    pub cost: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct UsageEffort {
    pub provider: String,
    pub model: String,
    pub effort: String,
    pub out: Whole,
    pub messages: Whole,
}
