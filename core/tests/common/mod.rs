//! The made-up data of the app, which has one of everything.
#![allow(dead_code)]
use std::sync::LazyLock;

use serde_json::Value;
use touchstone_core::core::{Core, FeedNews};
use touchstone_core::feed::{Feed, FeedAnswer};
use touchstone_core::http::Reply;
use touchstone_core::wire::basic::Time;
use touchstone_core::wire::projects::Project;

pub const NOW: Time = Time(1_800_000_000.0);
pub const SERVER: &str = "https://fixture.invalid";

static ALL: LazyLock<Value> = LazyLock::new(|| {
    let file = concat!(env!("CARGO_MANIFEST_DIR"), "/../apps/ios/Fixtures/fixtures.json");
    serde_json::from_slice(&std::fs::read(file).expect("the app has its made-up data")).expect("it is JSON")
});

/// Its times are seconds from now or what a clock shows, and its days are days ago.
fn timed(value: &Value) -> Value {
    match value {
        // Which hour it is matters only to who looks at it.
        Value::String(text) if text.starts_with('=') => serde_json::to_value(NOW).expect("a moment"),
        Value::String(text) => match (text.get(..1), text.get(1..).and_then(|rest| rest.parse::<f64>().ok())) {
            (Some("#"), Some(ago)) => (NOW.0 + ago).into(),
            (Some("@"), Some(ago)) => serde_json::to_value(NOW.after(ago)).expect("a moment"),
            (Some("D"), Some(ago)) => serde_json::to_value(NOW.after(-ago * 86400.0))
                .expect("a moment")
                .as_str()
                .map(|it| it[..10].into())
                .expect("text"),
            _ => value.clone(),
        },
        Value::Array(items) => items.iter().map(timed).collect(),
        Value::Object(fields) => fields.iter().map(|(name, value)| (name.clone(), timed(value))).collect(),
        _ => value.clone(),
    }
}

pub fn answer(path: &str) -> Value {
    timed(ALL.get(path).unwrap_or_else(|| panic!("nothing is made up for {path}")))
}

pub fn reply(body: &Value) -> Reply {
    Reply { status: 200, body: serde_json::to_vec(body).expect("JSON"), ..Default::default() }
}

pub fn told(feed: Feed, body: &Value) -> FeedNews {
    Core::new(SERVER.into(), None).take(feed, reply(body), NOW).expect("it is understood")
}

pub fn projects_of(body: &Value) -> Vec<Project> {
    match told(Feed::Projects, body).told {
        Some(FeedAnswer::Projects { changed, .. }) => changed,
        other => panic!("{other:?}"),
    }
}

pub fn projects() -> Vec<Project> {
    projects_of(&answer("/v1/projects"))
}
