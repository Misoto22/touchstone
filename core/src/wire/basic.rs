use std::ops::Deref;

use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error};

/// A whole number, which each language has as its usual one.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, PartialOrd, Ord, Hash, Deserialize, Serialize)]
pub struct Whole(pub i64);

impl Deref for Whole {
    type Target = i64;

    fn deref(&self) -> &i64 {
        &self.0
    }
}

/// A moment, in seconds since 1970.
#[derive(Debug, Clone, Copy, Default, PartialEq, PartialOrd)]
pub struct Time(pub f64);

impl Time {
    /// Python writes as many digits after the second as it has, up to six; GitHub writes none.
    pub fn read(text: &str) -> Option<Time> {
        let at: jiff::Timestamp = text.parse().ok()?;
        Some(Time(at.as_microsecond() as f64 / 1e6))
    }

    pub fn since(self, earlier: Time) -> f64 {
        self.0 - earlier.0
    }

    pub fn after(self, seconds: f64) -> Time {
        Time(self.0 + seconds)
    }
}

impl<'de> Deserialize<'de> for Time {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        let text = <std::borrow::Cow<'de, str>>::deserialize(from)?;
        Time::read(&text).ok_or_else(|| D::Error::custom(format!("no time: {text}")))
    }
}

/// As other programs wrote it down, and nothing where it is no time.
pub(crate) fn read_if_any<'de, D: Deserializer<'de>>(from: D) -> Result<Option<Time>, D::Error> {
    let text = <Option<std::borrow::Cow<'de, str>>>::deserialize(from)?;
    Ok(text.and_then(|text| Time::read(&text)))
}

impl Serialize for Time {
    fn serialize<S: Serializer>(&self, to: S) -> Result<S::Ok, S::Error> {
        match jiff::Timestamp::from_microsecond((self.0 * 1e6).round() as i64) {
            Ok(at) => to.collect_str(&at),
            Err(problem) => Err(serde::ser::Error::custom(problem)),
        }
    }
}

/// An address on the web.
#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Deserialize, Serialize)]
pub struct Url(pub String);

#[cfg(feature = "uniffi")]
mod bridged {
    use super::{Time, Url, Whole};

    uniffi::custom_type!(Whole, i64, { try_lift: |it| Ok(Whole(it)), lower: |it| it.0 });
    uniffi::custom_type!(Time, f64, { try_lift: |it| Ok(Time(it)), lower: |it| it.0 });
    uniffi::custom_type!(Url, String, { try_lift: |it| Ok(Url(it)), lower: |it| it.0 });
}
