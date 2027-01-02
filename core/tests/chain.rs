//! How well the way of a change to people is, link by link.
mod common;

use common::{NOW, SERVER, answer, reply};
use serde_json::{Value, json};
use touchstone_core::core::Core;
use touchstone_core::derive::chain::{Chain, ChainAim, ChainKind, ChainState, ChainWhy};
use touchstone_core::feed::Feed;
use touchstone_core::wire::basic::Whole;

struct World {
    projects: Value,
    places: Option<Value>,
}

impl World {
    /// One repository with a CI and a deployment that went well, and one place that answers.
    fn new() -> World {
        let run = |id: i64, name: &str, delivers: bool| {
            json!({"id": id, "name": name, "title": "x", "branch": "main", "url": "https://x.y", "proposed": false, "state": "passed",
                "started": "2027-01-15T07:00:00Z", "finished": "2027-01-15T07:01:00Z", "done": 1, "total": 1, "now": "", "usual": 60.0,
                "delivers": delivers, "event": "push", "commit": "", "path": format!("{name}.yml"), "faults": []})
        };
        let flow = |name: &str, delivers: bool, host: &str| {
            json!({"path": format!("{name}.yml"), "name": name, "starts": ["push"], "delivers": delivers,
                "to": if delivers { json!([{"host": host, "environment": ""}]) } else { json!([]) }, "inputs": []})
        };
        let mut projects = answer("/v1/projects");
        let mut one = projects["projects"][0].clone();
        let mut place = one["repositories"][0].clone();
        place["repository"] = "a/b".into();
        (place["problem"], place["unread"]) = ("".into(), "".into());
        place["actions"] = json!({"workflows": [run(1, "ci", false), run(2, "ship", true)], "past": [],
            "flows": [flow("ci", false, ""), flow("ship", true, "docker")], "problem": ""});
        let commits: Vec<Value> = (0..6)
            .map(|at| json!({"title": format!("c{at}"), "at": "2027-01-15T06:00:00Z", "url": format!("https://github.com/a/b/commit/{at}{}", "a".repeat(39))}))
            .collect();
        place["development"]["commits"] = commits.into();
        (one["name"], one["repositories"]) = ("b".into(), json!([place]));
        projects["projects"] = json!([one]);
        World { projects, places: Some(json!([place_of("production", 2)])) }
    }

    fn actions(&mut self) -> &mut Value {
        &mut self.projects["projects"][0]["repositories"][0]["actions"]
    }

    fn chain(&self) -> Chain {
        let core = Core::new(SERVER.into(), None);
        core.take(Feed::Projects, reply(&self.projects), NOW).unwrap();
        if let Some(places) = &self.places {
            core.take(Feed::Deployed, reply(&json!({"at": "2027-01-15T08:00:00Z", "places": places})), NOW).unwrap();
            let mut releases = answer("/v1/releases");
            releases["apps"] = json!([]);
            core.take(Feed::Releases, reply(&releases), NOW).unwrap();
        }
        core.chains().remove(0)
    }

    fn states(&self) -> Vec<(ChainKind, ChainState)> {
        self.chain().links.iter().map(|link| (link.kind, link.state)).collect()
    }
}

fn place_of(environment: &str, commit: usize) -> Value {
    json!({"project": "b", "repository": "a/b", "environment": environment, "service": "", "machine": "", "host": "", "url": "https://b.example/x",
        "version": "", "commit": format!("{commit}{}", "a".repeat(39)), "at": "2027-01-15T07:00:00Z", "state": "live", "health": "up", "fault": "", "milliseconds": 90,
        "asked": "2027-01-15T07:59:00Z", "log": "", "services": []})
}

fn link(chain: &Chain, kind: ChainKind) -> (ChainState, ChainWhy) {
    chain.links.iter().find(|link| link.kind == kind).map(|link| (link.state, link.why)).expect("it has that link")
}

#[test]
fn all_is_well_from_the_commit_to_the_address() {
    use ChainKind::*;
    let well = [Code, Ci, Runner, Delivery, Environment, Address].map(|kind| (kind, ChainState::Well));
    assert_eq!(World::new().states(), well);
    assert_eq!(World::new().chain().state, ChainState::Well);
}

#[test]
fn what_is_behind_the_first_fault_is_marked_as_that() {
    let mut world = World::new();
    world.actions()["workflows"][0]["state"] = "failed".into();
    world.actions()["workflows"][0]["faults"] = json!([{"kind": "test", "who": "agent", "said": "1 failed"}]);
    world.places.as_mut().unwrap()[0]["health"] = "down".into();
    let chain = world.chain();
    assert_eq!((chain.state, chain.broken), (ChainState::Broken, Some(Whole(1))));
    assert_eq!(
        chain.links.iter().map(|link| link.is_behind).collect::<Vec<_>>(),
        [false, false, true, true, true, true]
    );
    assert_eq!(chain.links[1].fault.as_ref().unwrap().said, "1 failed");
    assert_eq!(link(&chain, ChainKind::Address), (ChainState::Broken, ChainWhy::Down));
}

#[test]
fn a_bill_is_the_fault_of_the_machine_and_not_of_the_checks() {
    let mut world = World::new();
    world.actions()["workflows"][0]["state"] = "unstarted".into();
    world.actions()["workflows"][0]["faults"] = json!([{"kind": "billing", "who": "owner", "said": "payment"}]);
    let chain = world.chain();
    assert_eq!(link(&chain, ChainKind::Ci), (ChainState::Unknown, ChainWhy::NotBegun));
    assert_eq!(link(&chain, ChainKind::Runner), (ChainState::Broken, ChainWhy::NoMachine));
}

#[test]
fn what_is_not_read_yet_is_never_called_missing() {
    let mut world = World::new();
    *world.actions() = json!({"workflows": null, "past": [], "flows": null, "problem": ""});
    world.places = None;
    let chain = world.chain();
    for kind in [ChainKind::Ci, ChainKind::Delivery, ChainKind::Environment] {
        assert_eq!(link(&chain, kind), (ChainState::Unknown, ChainWhy::NotRead));
    }
    world.places = Some(json!([]));
    *world.actions() = json!({"workflows": [], "past": [], "flows": [], "problem": ""});
    let chain = world.chain();
    for kind in [ChainKind::Ci, ChainKind::Delivery, ChainKind::Environment] {
        assert_eq!(link(&chain, kind), (ChainState::Absent, ChainWhy::NotSetUp));
    }
}

#[test]
fn a_host_that_takes_each_push_or_an_owner_who_does_it_is_a_delivery() {
    let mut world = World::new();
    world.actions()["workflows"].as_array_mut().unwrap().pop();
    world.actions()["flows"].as_array_mut().unwrap().pop();
    assert_eq!(link(&world.chain(), ChainKind::Delivery), (ChainState::Well, ChainWhy::ByHand));
    world.places.as_mut().unwrap()[0]["host"] = "vercel".into();
    assert_eq!(link(&world.chain(), ChainKind::Delivery), (ChainState::Well, ChainWhy::ByHost));
    world.places.as_mut().unwrap()[0]["state"] = "failed".into();
    assert_eq!(link(&world.chain(), ChainKind::Delivery), (ChainState::Broken, ChainWhy::DeployFailed));
}

#[test]
fn an_image_on_a_shelf_is_a_build_and_not_a_delivery() {
    let mut world = World::new();
    world.actions()["flows"][1]["to"][0]["host"] = "registry".into();
    let chain = world.chain();
    assert_eq!(link(&chain, ChainKind::Build), (ChainState::Well, ChainWhy::Fine));
    assert_eq!(link(&chain, ChainKind::Delivery), (ChainState::Well, ChainWhy::ByHand));
}

#[test]
fn between_two_environments_it_is_counted_what_waits() {
    let mut world = World::new();
    world.places = Some(json!([place_of("production", 4), place_of("staging", 1), place_of("Preview – web", 0)]));
    let lanes = world.chain().lanes;
    let told: Vec<_> = lanes.iter().map(|lane| (lane.aim, lane.waiting, lane.places[0].behind)).collect();
    assert_eq!(
        told,
        [
            (ChainAim::Preview, Some(Whole(0)), Some(Whole(0))),
            (ChainAim::Staging, Some(Whole(1)), Some(Whole(1))),
            (ChainAim::Production, Some(Whole(3)), Some(Whole(4))),
        ]
    );
    // What has no name that says it is for people, where nothing else is.
    world.places = Some(json!([place_of("containers", 4)]));
    let lanes = world.chain().lanes;
    assert_eq!(
        lanes.iter().map(|lane| (lane.aim, lane.places.len())).collect::<Vec<_>>(),
        [(ChainAim::Staging, 0), (ChainAim::Production, 1)]
    );
}

#[test]
fn names_tell_whom_an_environment_is_for() {
    assert!(["staging", "qa-eu", "TestFlight"].iter().all(|name| ChainAim::of(name) == Some(ChainAim::Staging)));
    assert!(
        ["Production – web", "prod", "github-pages"]
            .iter()
            .all(|name| ChainAim::of(name) == Some(ChainAim::Production))
    );
    assert!(["Preview – web", "dev_eu"].iter().all(|name| ChainAim::of(name) == Some(ChainAim::Preview)));
    assert_eq!(ChainAim::of("containers"), None);
}
