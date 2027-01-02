mod common;

use common::{NOW, answer, told};
use serde_json::{Value, json};
use touchstone_core::derive::outlook::{EventAbout, Outlook, outlook_news, outlook_told};
use touchstone_core::feed::{Feed, FeedAnswer};
use touchstone_core::wire::projects::Outcome;

fn outlook(body: &Value) -> Outlook {
    match told(Feed::Projects, body).told {
        Some(FeedAnswer::Projects { outlook, .. }) => outlook,
        other => panic!("{other:?}"),
    }
}

fn all() -> Value {
    answer("/v1/projects")
}

fn each_place(body: &mut Value, change: impl Fn(&mut Value)) {
    for project in body["projects"].as_array_mut().unwrap() {
        project["repositories"].as_array_mut().unwrap().iter_mut().for_each(&change);
    }
}

#[test]
fn only_what_was_not_there_before_is_new() {
    let outlook = outlook(&all());
    assert!(outlook.events.len() > 2);
    assert!(outlook_news(&outlook, None).is_empty());
    let told = outlook_told(&outlook, None);
    assert!(outlook_news(&outlook, Some(told.clone())).is_empty());
    let but_one: Vec<String> = told.into_iter().filter(|fact| !outlook.events[0].facts.contains(fact)).collect();
    assert_eq!(outlook_news(&outlook, Some(but_one)), [outlook.events[0].clone()]);
}

#[test]
fn another_workflow_that_fails_is_new_again() {
    let mut body = all();
    let told = outlook_told(&outlook(&body), None);
    let at = body["projects"].as_array().unwrap().iter().position(|project| project["name"] == "harbour").unwrap();
    let flows = body["projects"][at]["repositories"][0]["actions"]["workflows"].as_array_mut().unwrap();
    let mut flow = flows.iter().find(|flow| flow["state"] == "failed").unwrap().clone();
    (flow["id"], flow["name"]) = (999.into(), "Nightly".into());
    flows.push(flow);
    let worse = outlook(&body);
    let news = outlook_news(&worse, Some(told.clone()));
    assert_eq!(news.iter().map(|event| event.project.as_str()).collect::<Vec<_>>(), ["harbour"]);
    // And one of the two put right is no news.
    assert!(outlook_news(&outlook(&all()), Some(outlook_told(&worse, Some(told)))).is_empty());
}

#[test]
fn what_is_not_known_for_a_moment_is_not_told_again() {
    let (seen, mut blind) = (outlook(&all()), all());
    each_place(&mut blind, |place| (place["development"], place["actions"]["workflows"]) = (Value::Null, Value::Null));
    let blind = outlook(&blind);
    assert_eq!(blind.unknown.0, all()["projects"].as_array().unwrap().len() as i64);
    let mut told = outlook_told(&blind, Some(outlook_told(&seen, None)));
    told = outlook_told(&Outlook::default(), Some(told));
    assert!(outlook_news(&seen, Some(told)).is_empty());
}

#[test]
fn the_most_pressing_project_comes_first() {
    let outlook = outlook(&all());
    assert_eq!((outlook.needing.len(), outlook.needing[0].as_str()), (3, "lantern"));
    let mut ids: Vec<_> = outlook.matters.iter().map(|matter| matter.id.as_str()).collect();
    ids.dedup();
    assert_eq!(ids.len(), outlook.matters.len());
}

#[test]
fn what_is_out_of_sight_needs_nobody() {
    let mut body = all();
    for project in body["projects"].as_array_mut().unwrap() {
        project["shelf"] = "hidden".into();
    }
    assert_eq!(outlook(&body), Outlook::default());
}

#[test]
fn the_allowance_is_the_latest_word_on_each_window() {
    let word = |name: &str, used: f64, hours: f64| json!({"name": name, "used": used, "seen": serde_json::to_value(NOW.after(-hours * 3600.0)).unwrap(), "limit": 0.9});
    let mut body = all();
    each_place(&mut body, |place| place["allowance"] = json!([]));
    let places = &mut body["projects"];
    places[0]["repositories"][0]["allowance"] = json!([word("seven_day", 0.9, 48.0), word("five_hour", 0.95, 6.0)]);
    places[1]["repositories"][0]["allowance"] = json!([word("seven_day", 0.1, 1.0)]);
    let windows = outlook(&body).allowance;
    assert_eq!(
        windows.iter().map(|window| (window.used, window.is_spent)).collect::<Vec<_>>(),
        [(0.95, true), (0.1, false)]
    );
    assert!(windows[0].until.0 < NOW.0 && windows[1].until.0 > NOW.0);
}

#[test]
fn what_became_of_a_task_is_told() {
    let of = |outcome: &str| {
        let mut body = all();
        let run = &mut body["projects"][0]["repositories"][0]["runs"][0];
        (run["id"], run["loop"], run["title"], run["outcome"]) =
            ("t".into(), "task".into(), "Add".into(), outcome.into());
        outlook(&body).events.into_iter().find(|event| matches!(event.about, EventAbout::Finished { .. }))
    };
    let event = of("clean").unwrap();
    assert_eq!((event.project.as_str(), event.facts), ("lantern", vec!["example/lantern run t clean".to_owned()]));
    assert_eq!(event.about, EventAbout::Finished { title: "Add".into(), outcome: Outcome::Clean });
    assert_eq!(of("proposed"), None, "it is told as what waits for the owner");
}
