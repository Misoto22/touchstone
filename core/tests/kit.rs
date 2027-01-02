//! What is made of the MCP servers and skills of all machines.
mod common;

use common::answer;
use serde_json::json;
use touchstone_core::derive::kit::{KitScope, KitServer, KitState, KitView, command_line, command_words, kit_view};
use touchstone_core::wire::kit::{Kit, KitSwitches, McpServer};

fn kit() -> Kit {
    serde_json::from_value(answer("/v1/kit")).expect("a kit")
}

fn named<'a>(view: &'a KitView, name: &str) -> &'a KitServer {
    view.servers.iter().find(|it| it.name == name).expect(name)
}

#[test]
fn a_shared_server_is_one_line_with_all_its_places() {
    let view = kit_view(&kit(), KitScope::default());
    let names: Vec<&str> = view.servers.iter().map(|it| it.name.as_str()).collect();
    // The shared ones in the order of their owner, and then those of the programs.
    assert_eq!(
        names,
        ["docs", "tracker", "browser", "claude.ai Calendar", "claude.ai Mail", "design", "notebook", "recorder"]
    );
    let tracker = named(&view, "tracker");
    assert_eq!((tracker.state, tracker.places.len()), (KitState::Missing, 6));
    let missing: Vec<&str> =
        tracker.places.iter().filter(|it| !it.missing.is_empty()).map(|it| it.machine.as_str()).collect();
    assert_eq!(missing, ["mini", "mini"]);
    assert_eq!(named(&view, "docs").state, KitState::Ready);
    assert_eq!(named(&view, "design").state, KitState::SignIn);
}

#[test]
fn what_can_be_taken_over_is_offered() {
    let mut kit = kit();
    let offers = |kit: &Kit, name: &str| named(&kit_view(kit, KitScope::default()), name).offer.clone();
    let offer = offers(&kit, "recorder").expect("an offer");
    assert_eq!((offer.command.as_str(), offer.variables), ("recorder-mcp", vec!["RECORDER_PASSWORD".to_owned()]));
    assert_eq!(offers(&kit, "design").expect("an offer").url, "https://design.example/mcp");
    assert!(offers(&kit, "docs").is_none(), "it is there already");
    assert!(offers(&kit, "claude.ai Mail").is_some_and(|it| it.name == "mail"), "at its address");
    kit.machines[0].servers[0].has_login = true;
    assert!(offers(&kit, "design").is_none(), "nobody knows its token");
}

#[test]
fn the_nearest_switch_counts() {
    let kit = kit();
    let of = |project: &str, own: Option<serde_json::Value>| {
        let own = own.map(|it| serde_json::from_value::<KitSwitches>(it).expect("switches"));
        let view = kit_view(&kit, KitScope { project: project.into(), own, ..KitScope::default() });
        let tracker = named(&view, "tracker");
        (tracker.is_on, tracker.is_own, tracker.is_on_else)
    };
    assert_eq!(of("", None), (true, false, true));
    assert_eq!(of("lantern", None), (false, true, true));
    assert_eq!(of("lantern", Some(json!({}))), (false, false, false));
    assert_eq!(of("lantern", Some(json!({"servers": {"tracker": true}}))), (true, true, false));
}

#[test]
fn skills_that_nobody_used_are_named_when_all_is_counted() {
    let mut kit = kit();
    let view = kit_view(&kit, KitScope::default());
    // One that is off already is no news.
    assert_eq!(view.unused, ["crash-logs", "pdf-forms", "slides"]);
    let notes = view.skills.iter().find(|it| it.name == "release-notes").expect("a skill");
    assert_eq!((notes.uses.map(|it| it.0), notes.machines.len(), notes.providers.len()), (Some(82), 2, 2));
    kit.machines[1].is_counted = false;
    assert!(kit_view(&kit, KitScope::default()).unused.is_empty());
}

#[test]
fn a_session_has_what_its_machine_and_its_program_have() {
    let scope = KitScope { machine: "workshop".into(), provider: "codex".into(), ..KitScope::default() };
    let view = kit_view(&kit(), scope);
    let names: Vec<&str> = view.servers.iter().map(|it| it.name.as_str()).collect();
    assert_eq!(names, ["docs", "tracker", "browser"]);
    assert_eq!(view.skills.len(), 2, "one of its own, and one that all share");
    assert!(view.servers.iter().all(|it| it.places.len() == 1));
}

#[test]
fn a_command_is_read_as_a_terminal_reads_it() {
    let words = |line: &str| command_words(line);
    let of = |all: &[&str]| Some(all.iter().map(|it| (*it).to_owned()).collect::<Vec<_>>());
    assert_eq!(words("npx -y  browser-mcp"), of(&["npx", "-y", "browser-mcp"]));
    assert_eq!(words(r#"run --name "my things" '' a\ b"#), of(&["run", "--name", "my things", "", "a b"]));
    assert_eq!(words("run 'never closed"), None);
    let args = vec!["--at".to_owned(), "/my files/it's here".to_owned()];
    let server = McpServer { command: "files".into(), args: args.clone(), ..McpServer::default() };
    assert_eq!(words(&command_line(&server)), Some([vec!["files".to_owned()], args].concat()));
}

#[test]
fn a_connector_is_one_line_with_what_it_brings_along() {
    let mut kit = kit();
    let view = kit_view(&kit, KitScope::default());
    let mail = named(&view, "claude.ai Mail");
    assert_eq!((mail.title.as_str(), mail.is_connector, mail.tools.0, mail.skills.len()), ("Mail", true, 31, 2));
    assert!(mail.icon.starts_with("data:image/png"));
    let offer = mail.offer.clone().expect("others can have it at its address");
    assert_eq!((offer.name.as_str(), offer.url.as_str()), ("mail", "https://mail.example/mcp"));
    // Kept for all, it is the same one still, and a switch turns both names.
    kit.servers.push(offer);
    let view = kit_view(&kit, KitScope::default());
    assert!(view.servers.iter().all(|it| it.name != "claude.ai Mail"));
    let mail = named(&view, "mail");
    assert_eq!((mail.title.as_str(), mail.names.len(), mail.is_connector), ("Mail", 2, true));
    assert!(mail.places.iter().any(|it| it.provider == "codex"));
}

#[test]
fn skills_say_whether_they_are_kept_for_all() {
    let view = kit_view(&kit(), KitScope::default());
    let of = |name: &str| view.skills.iter().find(|it| it.name == name).expect(name);
    let notes = of("release-notes");
    assert_eq!(
        (notes.is_shared, notes.source.as_str(), notes.differs.as_slice()),
        (true, "", &["workshop".into()][..])
    );
    assert_eq!((of("translate").is_shared, of("translate").source.as_str()), (false, "studio"));
    assert!(of("crash-logs").source.is_empty(), "its app keeps it up to date");
    assert!(of("slides").has_versions);
    // Together are taken only those of which there is no doubt.
    let loose: Vec<&str> = view.loose.iter().flat_map(|it| it.names.iter().map(String::as_str)).collect();
    assert_eq!(loose, ["lantern-design", "old-deploy", "pdf-forms", "query-plans", "translate"]);
}

#[test]
fn what_stays_in_the_way_of_a_shared_server_is_said() {
    let mut kit = kit();
    kit.machines[0].laid.servers[0].state = "own".into();
    kit.machines[0].laid.servers[1].state = "failed".into();
    kit.machines[0].laid.servers[1].problem = "no room".into();
    let view = kit_view(&kit, KitScope::default());
    let docs = named(&view, "docs");
    let states: Vec<KitState> = docs.places.iter().take(2).map(|it| it.state).collect();
    assert_eq!((states, docs.places[1].problem.as_str()), (vec![KitState::Own, KitState::Failed], "no room"));
}
