//! What makes pictures and films, what they made, and the language models on the owner's machines.

use serde::{Deserialize, Serialize};

use super::basic::{Time, Whole};

/// A place that makes pictures: ComfyUI on a machine, or a provider.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Studio {
    /// The machine, or `@` with the provider.
    pub id: String,
    pub provider: String,
    pub name: String,
    pub problem: String,
    pub needs_key: bool,
    pub memory: Option<StudioMemory>,
    pub works: Vec<StudioWork>,
    pub models: Vec<StudioModel>,
}

/// Bytes of its graphics card.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StudioMemory {
    pub total: f64,
    pub free: f64,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum StudioUse {
    Image,
    Video,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StudioModel {
    /// What it is asked for with.
    pub id: String,
    pub name: String,
    pub r#use: StudioUse,
    /// Why it cannot be asked for from here.
    pub problem: String,
    /// Out of words alone, and out of a picture.
    pub writes: bool,
    pub edits: bool,
    /// Such as `3:2`. Empty: it chooses itself.
    pub shapes: Vec<String>,
    pub seeds: bool,
    pub price: StudioPrice,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StudioPrice {
    pub way: StudioWay,
    /// Dollars for one `unit`. Nil: nobody says it.
    pub amount: Option<f64>,
    pub unit: String,
    /// Dollars for one as it is asked for here.
    pub each: Option<f64>,
}

/// What it takes to make one.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum StudioWay {
    Free,
    /// A part of what is left of a subscription.
    Plan,
    /// Money. So is what this version does not know.
    #[default]
    #[serde(other)]
    Paid,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StudioWork {
    pub id: String,
    /// Where it is made, which only the gallery says.
    #[serde(default)]
    pub studio: String,
    pub state: StudioWorkState,
    pub words: String,
    pub model: String,
    /// The `id` of that model.
    pub of: String,
    pub r#use: StudioUse,
    /// Empty where the program that asked did not say who it is.
    pub project: String,
    pub session: String,
    pub at: Option<Time>,
    pub finished: Option<Time>,
    pub files: Whole,
    /// From 0 to 1, where that is known.
    #[serde(default)]
    pub progress: Option<f64>,
    /// Counts the pictures of how far it is.
    #[serde(default)]
    pub look: Whole,
    pub width: Whole,
    pub height: Whole,
    pub seed: String,
    /// Began with a picture.
    pub edits: bool,
    /// Dollars.
    pub cost: Option<f64>,
    pub problem: String,
    /// It can be asked for again as it was.
    pub repeats: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum StudioWorkState {
    Running,
    Waiting,
    Done,
    Failed,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct StudiosAnswer {
    pub studios: Vec<Studio>,
}

/// Everything that was made, the last one first.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct GalleryAnswer {
    pub works: Vec<StudioWork>,
}

/// A picture that is asked for.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct PictureWish {
    pub model: String,
    pub words: String,
    pub shape: Option<String>,
    pub number: Whole,
    /// As text, since some are larger than every language can count.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    #[serde(skip_serializing_if = "Option::is_none")]
    pub seed: Option<String>,
    /// One that is there, to begin with.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub begin: Option<PictureStart>,
    /// Or a file that was sent along before.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub file: String,
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub project: String,
    /// What it costs was seen, and is this. Nil: nobody knows it.
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub agreed: bool,
    #[cfg_attr(feature = "uniffi", uniffi(default))]
    pub cost: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct PictureStart {
    pub studio: String,
    pub work: String,
    pub number: Whole,
}

/// A provider of pictures and models as it is set up here. Its key is never told.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Setup {
    pub id: String,
    pub name: String,
    pub wants: SetupWants,
    pub is_set: bool,
    pub address: String,
    pub problem: String,
    /// Its models for pictures, and the language models by name.
    pub draws: Whole,
    pub talkers: Vec<String>,
    /// Dollars that went there from here this month.
    pub spent: f64,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum SetupWants {
    Key,
    /// An address as well as a key.
    Address,
    #[default]
    #[serde(other)]
    Nothing,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct SetupsAnswer {
    pub setups: Vec<Setup>,
}

/// The servers with language models on one machine.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct LocalMachine {
    pub machine: String,
    pub name: String,
    pub problem: String,
    /// Nil until it has said something.
    pub at: Option<Time>,
    pub servers: Vec<LocalServer>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct LocalServer {
    /// Such as `Ollama`.
    pub kind: String,
    pub url: String,
    pub loads: bool,
    pub unloads: bool,
    pub models: Vec<LocalModel>,
    pub is_on: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct LocalModel {
    pub name: String,
    pub state: LocalState,
    /// Bytes on the disk and in memory. 0: it does not say.
    pub size: f64,
    pub memory: f64,
    /// Tokens.
    pub context: f64,
    pub sees: bool,
    /// Tokens in a second. 0: it does not say.
    pub speed: f64,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Copy, Default, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum LocalState {
    Loaded,
    Loading,
    Asleep,
    #[default]
    #[serde(other)]
    Off,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct LocalsAnswer {
    pub machines: Vec<LocalMachine>,
}
