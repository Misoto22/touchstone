mod common;

use serde_json::{Value, json};
use touchstone_core::deed::{Deed, ProgramDeed, deed_done, deed_request};
use touchstone_core::feed::{Feed, FeedAnswer};
use touchstone_core::http::Reply;
use touchstone_core::question::{Question, question_request, read_picture};
use touchstone_core::trouble::Trouble;
use touchstone_core::wire::automations::{Automation, AutomationPlan, Automations};
use touchstone_core::wire::basic::Whole;
use touchstone_core::wire::kit::KitKind;
use touchstone_core::wire::projects::CiDeploy;
use touchstone_core::wire::pulls::PullManner;
use touchstone_core::wire::sessions::{MannerMode, Opening, TalkKey, TalkVerdict};
use touchstone_core::wire::studios::PictureWish;

fn asked(deed: Deed) -> (String, Value) {
    let request = deed_request(deed);
    let body = serde_json::from_slice(&request.body.unwrap()).unwrap();
    (format!("{} {}", request.method, request.path), body)
}

fn talk() -> TalkKey {
    TalkKey { machine: "studio".into(), provider: "claude".into(), id: "a/b".into() }
}

#[test]
fn each_deed_goes_where_the_service_takes_it() {
    let task = Deed::SetTask { repository: "example/lantern".into(), text: "Do it".into(), agent: "task".into() };
    assert_eq!(
        asked(task),
        ("POST v1/repositories/example/lantern/tasks".into(), json!({"text": "Do it", "agent": "task"}))
    );
    let found = Deed::FoundProject {
        name: "garden".into(),
        owner: String::new(),
        description: String::new(),
        is_private: true,
    };
    assert_eq!(
        asked(found),
        ("POST v1/projects".into(), json!({"name": "garden", "owner": "", "description": "", "is_private": true}))
    );
    let program = Deed::Program {
        machine: "studio".into(),
        provider: "codex".into(),
        deed: ProgramDeed::SignIn,
        account: String::new(),
    };
    assert_eq!(
        asked(program),
        ("POST v1/control/machines/studio/programs/codex".into(), json!({"deed": "sign_in", "account": ""}))
    );
    assert_eq!(asked(Deed::Halt { talk: talk() }).0, "POST v1/sessions/studio/claude/a%2Fb/stop");
    let opening = Opening {
        text: "Not yet".into(),
        files: vec![],
        mode: MannerMode::Plan,
        name: String::new(),
        effort: String::new(),
        local: String::new(),
        chrome: false,
        switches: None,
        provider: String::new(),
        repository: String::new(),
        folder: "/code/lantern".into(),
        apart: false,
        work: None,
        after: None,
        copied: false,
        aside: false,
        again: false,
        later: false,
    };
    let (path, body) = asked(Deed::Ready { machine: "studio".into(), to: None, opening: opening.clone() });
    assert_eq!((path.as_str(), &body["text"], &body["ready"]), ("POST v1/sessions/studio", &json!(""), &json!(true)));
    assert_eq!(
        asked(Deed::Ready { machine: "studio".into(), to: Some(talk()), opening }).0,
        "POST v1/sessions/studio/claude/a%2Fb"
    );
    let waits = Deed::Rewrite { number: Whole(7), text: None, place: Some(Whole(0)), now: false };
    assert_eq!(asked(waits), ("PUT v1/sessions/waiting/7".into(), json!({"text": null, "place": 0, "now": false})));
    let verdict = TalkVerdict { ask: "r1".into(), allow: true, remember: true, ..Default::default() };
    assert_eq!(
        asked(Deed::Decide { talk: talk(), verdict }),
        (
            "POST v1/sessions/studio/claude/a%2Fb/answers".into(),
            json!({"ask": "r1", "allow": true, "answers": {}, "words": "", "remember": true})
        )
    );
    assert_eq!(asked(Deed::Archive { talk: talk(), away: false }).0, "DELETE v1/sessions/studio/claude/a%2Fb/archive");
    let away = Deed::PutTreesAway { machine: "studio".into(), folders: vec!["/code/a".into()] };
    assert_eq!(asked(away), ("POST v1/control/machines/studio/trees/away".into(), json!({"folders": ["/code/a"]})));
    let stop = |is_stopped| asked(Deed::StopMail { pair: "5e1f".into(), is_stopped }).0;
    assert_eq!((stop(true), stop(false)), ("PUT v1/mail/5e1f/stop".into(), "DELETE v1/mail/5e1f/stop".into()));
    let names = Deed::SetIcon { name: "牌境 & co?".into(), png: None };
    assert_eq!(asked(names).0, "DELETE v1/icons/%E7%89%8C%E5%A2%83%20%26%20co%3F");
    let rules = Deed::KeepRules { project: String::new(), rules: None };
    assert_eq!(asked(rules), ("POST v1/conventions".into(), json!({"project": "", "rules": null})));
    let off = Deed::TurnKit {
        kind: KitKind::Skills,
        names: vec!["poems".into()],
        is_on: Some(false),
        project: "lantern".into(),
    };
    let turn = json!({"kind": "skills", "names": ["poems"], "on": false, "project": "lantern"});
    assert_eq!(asked(off), ("POST v1/kit".into(), json!({"turn": turn})));
}

#[test]
fn what_is_done_with_a_pull_request_goes_by_its_session() {
    let manner = PullManner { mode: MannerMode::Auto, name: "m-1".into(), effort: "high".into(), chrome: false };
    let said = json!({"mode": "auto", "name": "m-1", "effort": "high", "chrome": false});
    let create = Deed::CreatePull { talk: talk(), manner: manner.clone() };
    assert_eq!(asked(create), ("POST v1/sessions/studio/claude/a%2Fb/pull".into(), said.clone()));
    let mend = Deed::MendPull { talk: talk(), manner };
    assert_eq!(asked(mend), ("POST v1/sessions/studio/claude/a%2Fb/pull/mend".into(), said));
    let merge = Deed::MergePull { talk: talk(), head: "5f0c".into() };
    assert_eq!(asked(merge), ("POST v1/sessions/studio/claude/a%2Fb/pull/merge".into(), json!({"head": "5f0c"})));
}

#[test]
fn what_is_done_at_cloudflare_names_its_target() {
    let back = Deed::ReturnWorker { id: "w1".into(), version: "v1".into(), instead_of: "v2".into() };
    let said = json!({"version": "v1", "instead_of": "v2"});
    assert_eq!(asked(back), ("POST v1/cloudflare/workers/w1/version".into(), said));
    assert_eq!(asked(Deed::PurgeSite { id: "z1".into() }).0, "POST v1/cloudflare/sites/z1/purge");
}

#[test]
fn a_question_beside_a_session_goes_to_a_copy_of_it() {
    let opening = Opening {
        text: "Why?".into(),
        files: vec![],
        mode: MannerMode::Plan,
        name: String::new(),
        effort: String::new(),
        local: String::new(),
        chrome: false,
        switches: None,
        provider: String::new(),
        repository: String::new(),
        folder: String::new(),
        apart: false,
        work: None,
        after: None,
        copied: true,
        aside: true,
        again: false,
        later: false,
    };
    let (path, body) = asked(Deed::Say { to: talk(), opening });
    assert_eq!(path, "POST v1/sessions/studio/claude/a%2Fb");
    assert_eq!((&body["mode"], &body["copy"], &body["aside"]), (&json!("plan"), &json!(true), &json!(true)));
}

#[test]
fn an_automation_is_read_and_written_in_the_same_words() {
    let told = common::told(Feed::Automations, &common::answer("/v1/automations"));
    let Some(FeedAnswer::Automations(Automations { automations, .. })) = told.told else { panic!() };
    let Automation { id, name, when, machine, wish, condition, .. } = automations[0].clone();
    let plan = AutomationPlan { name, when, machine, wish, condition };
    let (path, body) = asked(Deed::KeepAutomation { id: id.clone(), plan: plan.clone() });
    assert_eq!(path, format!("PUT v1/automations/{id}"));
    assert_eq!((&body["when"]["kind"], &body["wish"]["mode"]), (&json!("daily"), &json!("edits")));
    assert!(body["wish"].get("after").is_none());
    assert_eq!(asked(Deed::KeepAutomation { id: String::new(), plan }).0, "POST v1/automations");
    assert_eq!(
        asked(Deed::TurnAutomation { id: id.clone(), is_on: false }).0,
        format!("DELETE v1/automations/{id}/on")
    );
    assert_eq!(asked(Deed::RunAutomation { id: id.clone() }).0, format!("POST v1/automations/{id}/run"));
    assert_eq!(asked(Deed::RemoveAutomation { id: id.clone() }).0, format!("DELETE v1/automations/{id}"));
}

#[test]
fn a_file_goes_as_it_is() {
    let request = deed_request(Deed::SendAlong { name: "a b.png".into(), data: vec![1, 2] });
    assert_eq!((request.path.as_str(), request.body), ("v1/sent?name=a%20b.png", Some(vec![1, 2])));
    assert_eq!(request.headers[0].value, "application/octet-stream");
}

#[test]
fn a_question_says_which_part_it_wants() {
    let path = |after, before| {
        question_request(Question::Saying { talk: talk(), after, before, wait: None, is_far: false }).path
    };
    assert_eq!(path(None, None), "v1/sessions/studio/claude/a%2Fb");
    assert_eq!(path(Some(Whole(7)), None), "v1/sessions/studio/claude/a%2Fb?after=7");
    assert_eq!(path(None, Some(Whole(7))), "v1/sessions/studio/claude/a%2Fb?before=7");
    let files = Question::Files { machine: "studio".into(), folder: "/a b".into(), words: "c&d".into() };
    assert_eq!(question_request(files).path, "v1/sessions/studio/files?folder=%2Fa%20b&words=c%26d");
    let far = Question::Saying { talk: talk(), after: None, before: Some(Whole(7)), wait: None, is_far: true };
    assert_eq!(question_request(far).path, "v1/sessions/studio/claude/a%2Fb?before=7&far=1");
    let r#use = Question::Use { talk: talk(), r#use: "toolu_1".into() };
    assert_eq!(question_request(r#use).path, "v1/sessions/studio/claude/a%2Fb/uses/toolu_1");
    assert_eq!(question_request(Question::Tasks { talk: talk() }).path, "v1/sessions/studio/claude/a%2Fb/tasks");
    let picture = Question::Said { talk: talk(), picture: "7-0-ab".into(), width: Whole(560) };
    assert_eq!(question_request(picture).path, "v1/sessions/studio/claude/a%2Fb/pictures/7-0-ab?width=560");
}

#[test]
fn what_came_of_it_is_told() {
    let of = |status, body: &str| deed_done(Reply { status, body: body.into(), ..Default::default() });
    assert_eq!(of(201, r#"{"id": "s9"}"#).unwrap().id.as_deref(), Some("s9"));
    assert_eq!(of(201, r#"{"waiting": 3}"#).unwrap().waiting, Some(Whole(3)));
    assert_eq!(of(201, r#"{"account": "work"}"#).unwrap().id.as_deref(), Some("work"));
    assert_eq!(of(204, "").unwrap(), Default::default());
    assert_eq!(of(403, r#"{"problem": "not you"}"#), Err(Trouble::Told { problem: "not you".into() }));
    assert_eq!(of(403, ""), Err(Trouble::Refused));
    assert_eq!(of(502, ""), Err(Trouble::Away));
}

#[test]
fn a_picture_may_be_missing() {
    let of = |status| read_picture(Reply { status, body: vec![1], ..Default::default() });
    assert_eq!((of(200), of(404)), (Ok(Some(vec![1])), Ok(None)));
    assert_eq!(of(403), Err(Trouble::Refused));
}

#[test]
fn a_picture_is_asked_for_with_what_was_agreed() {
    let wish = PictureWish {
        model: "a/b".into(),
        words: "A lantern".into(),
        shape: Some("3:2".into()),
        number: Whole(2),
        seed: Some("18446744073709551615".into()),
        begin: None,
        file: String::new(),
        project: String::new(),
        agreed: true,
        cost: Some(0.05),
    };
    let (path, body) = asked(Deed::Draw { studio: "@fal".into(), wish: wish.clone() });
    assert_eq!(path, "POST v1/pictures/%40fal");
    assert_eq!((&body["seed"], &body["cost"]), (&json!(18446744073709551615_u64), &json!(0.05)));
    assert_eq!(
        asked(Deed::Draw { studio: "den".into(), wish: PictureWish { seed: None, ..wish } }).1["seed"],
        json!(null)
    );
    let again = Deed::DrawAgain { studio: "den".into(), work: "w/1".into(), is_same: true, agreed: false, cost: None };
    assert_eq!(asked(again).0, "POST v1/pictures/den/w%2F1/again");
    let hold = Deed::HoldModel { machine: "den".into(), url: "http://a".into(), model: "m".into(), is_loaded: false };
    assert_eq!(asked(hold), ("POST v1/local/den".into(), json!({"url": "http://a", "model": "m", "load": false})));
    assert_eq!(asked(Deed::TakeSetupAway { provider: "fal".into() }).0, "DELETE v1/setups/fal");
}

#[test]
fn what_is_done_with_the_ci_says_which_run_and_what() {
    let (repository, run) = (String::from("example/lantern"), Whole(4));
    let asked_of = CiDeploy {
        way: ".github/workflows/ship.yml".into(),
        version: "v2.0.0".into(),
        environment: "production".into(),
        inputs: [("dry".to_owned(), "true".to_owned())].into(),
    };
    assert_eq!(
        asked(Deed::Deploy { repository: repository.clone(), asked: asked_of }),
        (
            "POST v1/repositories/example/lantern/deploys".into(),
            json!({"way": ".github/workflows/ship.yml", "ref": "v2.0.0", "environment": "production", "inputs": {"dry": "true"}})
        )
    );
    let path = |deed| asked(deed).0;
    let at = "POST v1/repositories/example/lantern/workflows/4";
    assert_eq!(path(Deed::RunAgain { repository: repository.clone(), run, is_all: false }), format!("{at}/failed"));
    assert_eq!(path(Deed::CancelRun { repository: repository.clone(), run }), format!("{at}/cancel"));
    let environments = vec!["production".to_owned()];
    assert_eq!(
        asked(Deed::AnswerRun { repository: repository.clone(), run, environments, is_yes: true }),
        (format!("{at}/approval"), json!({"environments": ["production"], "is_yes": true}))
    );
    let between = Question::Between { repository, base: "a/b".into(), head: "v2".into() };
    assert_eq!(question_request(between).path, "v1/repositories/example/lantern/between?base=a%2Fb&head=v2");
    let take = Deed::TakeSkills { machine: "mini".into(), names: vec!["poems".into()] };
    assert_eq!(asked(take), ("POST v1/kit".into(), json!({"take": {"machine": "mini", "names": ["poems"]}})));
    let replace = Deed::ReplaceKit { machine: "mini".into(), names: vec!["poems".into()] };
    assert_eq!(asked(replace), ("POST v1/kit".into(), json!({"replace": {"machine": "mini", "names": ["poems"]}})));
    assert_eq!(asked(Deed::LookAtKit), ("POST v1/kit".into(), json!({"look": true})));
}
