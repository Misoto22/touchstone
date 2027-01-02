mod common;

use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};

use common::{NOW, SERVER, answer, reply};
use serde_json::{Value, json};
use touchstone_core::core::Core;
use touchstone_core::feed::{Feed, FeedAnswer};
use touchstone_core::http::{Reply, Request};
use touchstone_core::trouble::Trouble;
use touchstone_core::wire::projects::NeedKind;

/// A folder of its own for each test, gone at its end.
struct Folder(PathBuf);

impl Folder {
    fn new() -> Folder {
        static COUNT: AtomicU32 = AtomicU32::new(0);
        let name = format!("touchstone-{}-{}", std::process::id(), COUNT.fetch_add(1, Ordering::Relaxed));
        Folder(std::env::temp_dir().join(name))
    }

    fn core(&self) -> Core {
        Core::new(SERVER.into(), Some(self.0.to_str().unwrap().into()))
    }

    fn files(&self) -> Vec<PathBuf> {
        std::fs::read_dir(&self.0).into_iter().flatten().map(|entry| entry.unwrap().path()).collect()
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn header<'a>(request: &'a Request, name: &str) -> Option<&'a str> {
    request.headers.iter().find(|header| header.name == name).map(|header| header.value.as_str())
}

fn tagged(body: &Value, tag: &str) -> Reply {
    Reply { tag: Some(tag.into()), ..reply(body) }
}

fn names(told: Option<FeedAnswer>) -> (Vec<String>, Vec<String>) {
    match told {
        Some(FeedAnswer::Projects { changed, order, .. }) => {
            (changed.into_iter().map(|project| project.name).collect(), order)
        }
        other => panic!("{other:?}"),
    }
}

/// The answer with only these projects, as the service tells what is new.
fn part(whole: &Value, changed: &[usize], order: &[usize]) -> Value {
    let all = &whole["projects"];
    json!({
        "at": whole["at"],
        "projects": changed.iter().map(|at| &all[*at]).collect::<Vec<_>>(),
        "order": order.iter().map(|at| &all[*at]["name"]).collect::<Vec<_>>(),
    })
}

#[test]
fn it_waits_only_where_it_knows_what_it_has() {
    let core = Core::new(SERVER.into(), None);
    let first = core.ask(Feed::Control, Some(25));
    assert!(first.headers.is_empty() && first.path == "v1/control" && first.timeout == 20.0);
    core.take(Feed::Control, tagged(&answer("/v1/control"), "\"1\""), NOW).unwrap();
    let next = core.ask(Feed::Control, Some(25));
    assert_eq!((header(&next, "If-None-Match"), header(&next, "Prefer")), (Some("\"1\""), Some("wait=25")));
    assert!(next.timeout > 25.0);
    assert_eq!(header(&core.ask(Feed::Control, None), "Prefer"), None);
}

#[test]
fn what_has_not_changed_is_not_told_again() {
    let core = Core::new(SERVER.into(), None);
    core.take(Feed::Control, tagged(&answer("/v1/control"), "\"1\""), NOW).unwrap();
    let same = Reply { status: 304, at: Some("2027-01-15T08:00:10Z".into()), waited: true, ..Default::default() };
    let news = core.take(Feed::Control, same, NOW).unwrap();
    assert!(news.told.is_none() && news.at.since(NOW) == 10.0 && news.pause < 1.0);
    let plain = core.take(Feed::Control, Reply { status: 304, ..Default::default() }, NOW).unwrap();
    assert_eq!((plain.at, plain.pause), (NOW, 4.0));
}

#[test]
fn a_list_is_put_together_from_its_parts() {
    let (core, whole) = (Core::new(SERVER.into(), None), answer("/v1/projects"));
    let (_, every) = names(core.take(Feed::Projects, tagged(&whole, "1"), NOW).unwrap().told);
    assert_eq!(header(&core.ask(Feed::Projects, None), "Touchstone-Parts"), Some("1"));
    let news = core.take(Feed::Projects, tagged(&part(&whole, &[1], &[1, 0]), "2"), NOW).unwrap();
    assert_eq!(names(news.told), (vec![every[1].clone()], vec![every[1].clone(), every[0].clone()]));
    assert_eq!(header(&core.ask(Feed::Projects, None), "If-None-Match"), Some("2"));
}

/// A part that speaks of a project nobody has told of is no answer, and the next one asked for is the whole.
#[test]
fn a_part_without_its_whole_is_refused() {
    let (core, whole) = (Core::new(SERVER.into(), None), answer("/v1/projects"));
    assert_eq!(core.take(Feed::Projects, reply(&part(&whole, &[1], &[1, 0])), NOW), Err(Trouble::Mismatch));
    assert!(core.ask(Feed::Projects, Some(25)).headers.is_empty());
}

#[test]
fn parts_do_not_pile_up() {
    let (core, whole) = (Core::new(SERVER.into(), None), answer("/v1/projects"));
    core.take(Feed::Projects, tagged(&whole, "0"), NOW).unwrap();
    let asked = (1..60).find(|turn| {
        let is_whole = core.ask(Feed::Projects, Some(25)).headers.is_empty();
        core.take(Feed::Projects, tagged(&part(&whole, &[1], &[0, 1]), &turn.to_string()), NOW).unwrap();
        is_whole
    });
    assert_eq!(asked, Some(40));
}

#[test]
fn the_last_answers_are_there_at_the_next_start() {
    let (folder, whole) = (Folder::new(), answer("/v1/projects"));
    let core = folder.core();
    core.take(Feed::Projects, tagged(&whole, "1"), NOW).unwrap();
    core.take(Feed::Projects, tagged(&part(&whole, &[1], &[1, 0]), "2"), NOW).unwrap();
    core.take(Feed::Control, tagged(&answer("/v1/control"), "3"), NOW).unwrap();
    core.keep();

    let next = folder.core();
    let (changed, order) = names(next.remembered(Feed::Projects).unwrap().told);
    assert_eq!((changed.len(), &changed), (2, &order));
    assert_eq!(header(&next.ask(Feed::Projects, Some(25)), "If-None-Match"), Some("2"));
    assert!(matches!(next.remembered(Feed::Control).unwrap().told, Some(FeedAnswer::Control(_))));
    assert!(next.remembered(Feed::Runs).is_none());
    // Another service has its own.
    let other = Core::new("https://other.invalid".into(), Some(folder.0.to_str().unwrap().into()));
    assert!(other.remembered(Feed::Projects).is_none());
}

#[test]
fn a_damaged_file_is_as_good_as_none() {
    for damage in [&b"{"[..], b"", b"{}\n"] {
        let folder = Folder::new();
        let core = folder.core();
        core.take(Feed::Control, tagged(&answer("/v1/control"), "1"), NOW).unwrap();
        core.keep();
        for file in folder.files() {
            std::fs::write(file, damage).unwrap();
        }
        assert!(folder.core().remembered(Feed::Control).is_none());
    }
    let folder = Folder::new();
    let core = folder.core();
    core.take(Feed::Control, tagged(&answer("/v1/control"), "1"), NOW).unwrap();
    core.keep();
    let file = folder.files().remove(0);
    let data = std::fs::read(&file).unwrap();
    std::fs::write(&file, &data[..data.len() - 20]).unwrap();
    assert!(folder.core().remembered(Feed::Control).is_none(), "cut off");
}

#[test]
fn nothing_is_left_of_what_is_forgotten() {
    let folder = Folder::new();
    let core = folder.core();
    core.take(Feed::Control, tagged(&answer("/v1/control"), "1"), NOW).unwrap();
    core.keep();
    std::fs::write(folder.0.join("other.json"), "{}").unwrap();
    core.forget();
    assert_eq!(folder.files(), [folder.0.join("other.json")], "what others keep there stays");
    assert!(core.ask(Feed::Control, Some(25)).headers.is_empty() && core.remembered(Feed::Control).is_none());
}

#[test]
fn trouble_says_what_to_do() {
    let core = Core::new(SERVER.into(), None);
    let of = |status, body: &str| {
        core.take(Feed::Control, Reply { status, body: body.into(), ..Default::default() }, NOW).unwrap_err()
    };
    assert_eq!(of(401, ""), Trouble::Unnamed);
    assert_eq!(of(403, ""), Trouble::Refused);
    assert_eq!(of(500, ""), Trouble::Fault);
    assert_eq!(of(502, ""), Trouble::Away);
    assert_eq!(of(404, r#"{"problem": "gone"}"#), Trouble::Told { problem: "gone".into() });
    assert_eq!(of(404, "<html>"), Trouble::Stranger);
    assert_eq!(of(200, "{}"), Trouble::Mismatch);
    assert_eq!(of(200, "<html>"), Trouble::Stranger);
}

#[test]
fn only_what_is_shown_is_drawn() {
    let (core, mut whole) = (Core::new(SERVER.into(), None), answer("/v1/projects"));
    core.take(Feed::Projects, reply(&whole), NOW).unwrap();
    assert!(!core.graph(vec![NeedKind::Ci]).rows.is_empty());
    for project in whole["projects"].as_array_mut().unwrap() {
        project["shelf"] = "hidden".into();
    }
    core.take(Feed::Projects, reply(&whole), NOW).unwrap();
    assert!(core.graph(vec![NeedKind::Ci]).rows.is_empty());
}
