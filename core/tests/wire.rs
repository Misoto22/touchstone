use touchstone_core::wire::basic::Time;
mod common;

use common::{NOW, answer, reply, told};
use touchstone_core::feed::{Feed, FeedAnswer};
use touchstone_core::question::{
    read_changes, read_findings, read_jobs, read_saying, read_sought, read_systems, read_tasks, read_use,
};
use touchstone_core::wire::basic::Whole;
use touchstone_core::wire::changes::{ChangesNote, ChangesStatus, notes_said};
use touchstone_core::wire::control::TreeStays;
use touchstone_core::wire::projects::{CiJobState, CiWeight};
use touchstone_core::wire::pulls::{PullState, PullWay};
use touchstone_core::wire::sessions::{MailState, MailWay, SayingItemKind, TalkKey};

fn cart() -> TalkKey {
    TalkKey { machine: "studio".into(), provider: "claude".into(), id: "s1".into() }
}

#[test]
fn everything_the_service_says_is_understood() {
    let machine = || "studio".to_owned();
    for (feed, path) in [
        (Feed::Projects, "/v1/projects"),
        (Feed::Runs, "/v1/runs"),
        (Feed::Results, "/v1/results"),
        (Feed::Control, "/v1/control"),
        (Feed::Lasting, "/v1/control/lasting"),
        (Feed::Providers, "/v1/models"),
        (Feed::Talks, "/v1/sessions"),
        (Feed::Automations, "/v1/automations"),
        (Feed::Helpers, "/v1/helpers"),
        (Feed::Conventions, "/v1/conventions"),
        (Feed::Kit, "/v1/kit"),
        (Feed::Runners, "/v1/ci"),
        (Feed::Deployed, "/v1/deployments"),
        (Feed::Releases, "/v1/releases"),
        (Feed::Websites, "/v1/search"),
        (Feed::Cloudflare, "/v1/cloudflare"),
        (Feed::CloudflareWorker { id: "w1".into() }, "/v1/cloudflare/workers/w1"),
        (Feed::CloudflareSite { id: "z1".into() }, "/v1/cloudflare/sites/z1"),
        (Feed::Studios, "/v1/pictures"),
        (Feed::Gallery, "/v1/gallery"),
        (Feed::Locals, "/v1/local"),
        (Feed::Setups, "/v1/setups"),
        (Feed::Usage { days: Whole(30) }, "/v1/usage"),
        (Feed::Vitals { machine: machine() }, "/v1/control/machines/studio/vitals"),
        (Feed::Uses { machine: machine() }, "/v1/control/machines/studio/uses"),
        (Feed::Trees { machine: machine() }, "/v1/control/machines/studio/trees"),
        (Feed::Steward { project: "lantern".into() }, "/v1/stewards/lantern"),
        (Feed::Mail { talk: cart() }, "/v1/sessions/studio/claude/s1/mail"),
    ] {
        let news = told(feed, &answer(path));
        assert!(news.told.is_some() && news.at.0 <= NOW.0 + 1.0, "{path}");
    }
}

#[test]
fn the_pull_request_of_a_session_is_understood() {
    let key = |id: &str| TalkKey { machine: "studio".into(), provider: "claude".into(), id: id.into() };
    let of = |id: &str, body: &serde_json::Value| match told(Feed::Pull { talk: key(id) }, body).told {
        Some(FeedAnswer::Pull(told)) => told,
        other => panic!("{other:?}"),
    };
    let pull = of("s1", &answer("/v1/sessions/studio/claude/s1/pull")).pull.expect("it has one");
    let runs = pull.runs.expect("GitHub has said them");
    assert_eq!((pull.state, pull.way, pull.can_mend), (PullState::Open, PullWay::Rough, true));
    assert_eq!((runs[0].state, runs[1].state, runs[1].finished), (CiJobState::Failed, CiJobState::Running, None));
    let none = of("s6", &answer("/v1/sessions/studio/claude/s6/pull"));
    assert!(none.is_known && none.pull.is_none() && none.branch == "perf/first-start");

    // Words that a later service adds.
    let mut later = answer("/v1/sessions/studio/claude/s1/pull");
    (later["pull"]["way"], later["pull"]["state"]) = ("queued".into(), "locked".into());
    let pull = of("s1", &later).pull.expect("it has one");
    assert_eq!((pull.way, pull.state), (PullWay::Unknown, PullState::Other));
}

#[test]
fn what_one_page_asks_for_is_understood() {
    for r#use in ["t1", "t2", "t3", "t4", "b2"] {
        let told = read_use(reply(&answer(&format!("/v1/sessions/studio/claude/s1/uses/{use}")))).unwrap();
        assert!(!(told.answer.is_empty() && told.files.is_empty() && told.hits.is_empty()), "{use}");
    }
    assert!(!read_tasks(reply(&answer("/v1/sessions/studio/claude/s1/tasks"))).unwrap().tasks.is_empty());
    assert!(!read_saying(reply(&answer("/v1/sessions/studio/claude/s1"))).unwrap().items.is_empty());
    assert!(!read_systems(reply(&answer("/v1/control/systems"))).unwrap().is_empty());
    let jobs = read_jobs(reply(&answer("/v1/repositories/example/lantern/workflows/1/jobs"))).unwrap();
    assert!(jobs.jobs.is_some_and(|jobs| !jobs.is_empty()));
}

#[test]
fn pictures_come_with_what_was_said() {
    let saying = |item| {
        let told = serde_json::json!({"items": [item], "start": 0, "next": 9, "is_running": false, "problem": ""});
        read_saying(reply(&told)).unwrap().items.remove(0).pictures
    };
    let picture = serde_json::json!({"id": "7-0-ab", "width": 640, "height": 480, "type": "image/png"});
    let pictures = saying(serde_json::json!({"kind": "user", "text": "", "pictures": [picture]}));
    assert_eq!((pictures[0].id.as_str(), pictures[0].width.0), ("7-0-ab", 640));
    assert!(saying(serde_json::json!({"kind": "user", "text": "x"})).is_empty(), "an older service");
}

#[test]
fn a_worktree_says_why_it_stays_and_an_unknown_reason_keeps_it() {
    let mut told = answer("/v1/control/machines/studio/trees");
    told["trees"][0]["why"] = "haunted".into();
    let Some(FeedAnswer::Trees(trees)) = told_trees(&told) else { panic!() };
    assert_eq!(trees.trees[0].why, TreeStays::Unread);
    assert_eq!(trees.trees[1].why, TreeStays::Session);
    assert_eq!((trees.trees[2].why, trees.trees[2].is_merged), (TreeStays::Free, true));
}

fn told_trees(answer: &serde_json::Value) -> Option<FeedAnswer> {
    told(Feed::Trees { machine: "studio".into() }, answer).told
}

#[test]
fn what_agents_write_to_each_other_is_no_word_of_the_owner() {
    let said = read_saying(reply(&answer("/v1/sessions/studio/claude/s1"))).unwrap().items;
    let mails: Vec<_> = said.iter().filter(|item| item.kind == SayingItemKind::Mail).collect();
    let about = |place: usize| mails[place].mail.as_ref().unwrap();
    assert_eq!((about(0).way, about(0).is_sent, about(0).session.as_str()), (MailWay::Ask, false, "s3"));
    assert_eq!((about(1).way, about(1).is_sent), (MailWay::Reply, true));
    assert_eq!(about(2).state, MailState::Held);
    let Some(FeedAnswer::Mail(mail)) =
        told(Feed::Mail { talk: cart() }, &answer("/v1/sessions/studio/claude/s1/mail")).told
    else {
        panic!("no mail")
    };
    assert!(mail.is_on && mail.threads[0].letters.last().is_some_and(|it| it.state == MailState::Held));
}

/// A word that a later service adds stands for itself and breaks nothing.
#[test]
fn a_new_word_is_no_trouble() {
    let mut projects = answer("/v1/projects");
    projects["projects"][0]["repositories"][0]["runs"][0]["stages"][0]["name"] = "ponder".into();
    projects["projects"][0]["new"] = 1.into();
    assert!(!common::projects_of(&projects).is_empty());
}

#[test]
fn an_older_service_says_less() {
    let news = told(
        Feed::Projects,
        &serde_json::json!({"at": "2027-01-01T00:00:00Z", "projects": [{"name": "a", "repositories": []}]}),
    );
    let Some(FeedAnswer::Projects { changed, order, .. }) = news.told else { panic!() };
    assert!(changed[0].needs.is_none() && changed[0].shelf.is_none() && order == ["a"]);
}

#[test]
fn a_time_is_read_as_python_and_github_write_it() {
    let after = |text: &str| Time::read(text).map(|at| ((at.0 - 1_798_761_600.0) * 1e6).round() / 1e6);
    assert_eq!(after("2027-01-01T00:00:10Z"), Some(10.0));
    assert_eq!(after("2027-01-01T00:00:10.123456+00:00"), Some(10.123456));
    assert_eq!(after("2027-01-01T01:00:10.5+01:00"), Some(10.5));
    for text in ["", "yesterday", "2027-01-01T00:00:10."] {
        assert_eq!(after(text), None);
    }
}

#[test]
fn changes_are_numbered_and_noted_line_by_line() {
    let changes = read_changes(reply(&answer("/v1/sessions/studio/claude/s1/changes"))).unwrap();
    let file = &changes.files[0];
    assert_eq!(
        (changes.base.as_str(), file.status, file.added.0, file.removed.0),
        ("main", ChangesStatus::Changed, 15, 2)
    );
    let at = |line: usize| {
        let line = &file.pieces[0].lines[line];
        (line.old.map(|at| at.0), line.new.map(|at| at.0), line.text.as_str())
    };
    assert_eq!(at(0), (Some(1), Some(1), "import { Item } from \"./item\";"));
    assert_eq!(at(3), (Some(3), None, "const items: Item[] = [];"));
    assert_eq!(at(4), (None, Some(4), "const KEPT = \"cart\";"));
    assert_eq!(at(9), (Some(5), Some(9), "export function add(item: Item) {"));

    let note = |line: usize, text: &str| ChangesNote {
        path: file.path.clone(),
        line: file.pieces[0].lines[line].clone(),
        text: text.into(),
    };
    let said = notes_said(vec![note(4, "Name it after the shop. "), note(3, "Why?")]);
    let (went, came) = (
        said.find("store.ts:3` (removed)\n```diff\n-const items").unwrap(),
        said.find("store.ts:4`\n```diff\n+const KEPT").unwrap(),
    );
    assert!(went < came && said.ends_with("Name it after the shop."), "{said}");
}

#[test]
fn what_was_said_somewhere_is_found() {
    let sought = read_sought(reply(&answer("/v1/sessions/found"))).unwrap();
    assert!(sought.is_whole && sought.found[0].talk.id == "s1" && sought.found[0].places.len() == 2);
}

#[test]
fn what_an_audit_found_is_understood() {
    let found = read_findings(reply(&answer("/v1/helpers/studio/claude/s20/findings"))).unwrap();
    assert_eq!(found[0].weight, CiWeight::High);
}
