mod common;

use common::{NOW, answer, projects, projects_of, told};
use serde_json::{Value, json};
use touchstone_core::derive::activity::Activity;
use touchstone_core::derive::cloudflare::CloudflareAlertKind;
use touchstone_core::derive::graph::Graph;
use touchstone_core::derive::headline::{HeadlineKind, headline};
use touchstone_core::derive::jobs::jobs_at_once;
use touchstone_core::derive::matter::MatterKind;
use touchstone_core::derive::rules::{rules_example, rules_pieces};
use touchstone_core::derive::run::run_clock;
use touchstone_core::derive::store_app::{StoreAppStanding, StoreAppStation};
use touchstone_core::feed::{Feed, FeedAnswer};
use touchstone_core::wire::basic::Whole;
use touchstone_core::wire::cloudflare::Cloudflare;
use touchstone_core::wire::outside::StoreApp;
use touchstone_core::wire::projects::{CiJobs, NeedKind, Project, Repository, Run, StageState};

const URL: &str = "https://example.com/x";

fn ago(seconds: f64) -> Value {
    serde_json::to_value(NOW.after(-seconds)).unwrap()
}

fn stage(name: &str, state: &str, usual: Option<f64>, started: Option<f64>, seconds: Option<f64>) -> Value {
    json!({"name": name, "state": state, "usual": usual, "started": started.map(ago), "seconds": seconds,
           "result": "", "detail": "", "model": null, "tokens": null, "rounds": 1})
}

fn run(stages: Vec<Value>, outcome: Option<&str>) -> Value {
    json!({"id": "r", "loop": "audit", "title": "", "started": ago(100.0), "finished": null, "outcome": outcome,
           "detail": "", "fine": true, "follows": null, "pull": null, "attempts": 1, "stages": stages,
           "tool": "", "target": "", "calls": 0})
}

fn workflow(id: i64, state: &str, started: f64, ended: bool) -> Value {
    json!({"id": id, "name": "CI", "title": "", "branch": "main", "url": URL, "proposed": false, "state": state,
           "started": ago(started), "finished": ended.then(|| ago(0.0)), "done": 0, "total": 0, "now": "", "usual": 100,
           "event": "push", "commit": "", "path": "", "faults": []})
}

fn repository(name: &str, agents: Value, runs: Value, workflows: Value) -> Value {
    json!({"repository": name, "watched": true, "agents": agents, "takes_tasks": false, "tasks": [], "runs": runs,
           "pulls": [], "searched": [], "allowance": [], "unread": "", "problem": "",
           "actions": {"workflows": workflows, "past": [], "problem": ""}})
}

fn project(repositories: Vec<Value>) -> Project {
    projects_of(&json!({"at": ago(0.0), "projects": [{"name": "lantern", "repositories": repositories}]})).remove(0)
}

fn place(workflows: Value) -> Repository {
    project(vec![repository("example/lantern", json!([]), json!([]), workflows)]).repositories.remove(0)
}

/// The made-up projects, with something changed in the development of the first repository.
fn changed(change: impl Fn(&mut Value)) -> Repository {
    let mut body = answer("/v1/projects");
    change(&mut body["projects"][0]["repositories"][0]["development"]);
    projects_of(&body).remove(0).repositories.remove(0)
}

mod runs {
    use super::*;

    fn read(stages: Vec<Value>, outcome: Option<&str>) -> Run {
        serde_json::from_value(run(stages, outcome)).unwrap()
    }

    #[test]
    fn steps_count_by_the_time_they_take() {
        let going = read(
            vec![
                stage("scout", "done", Some(60.0), Some(90.0), Some(60.0)),
                stage("repair", "running", Some(120.0), Some(30.0), None),
                stage("verify", "ahead", Some(20.0), None, None),
            ],
            None,
        );
        let clock = run_clock(&going, NOW);
        assert!((clock.share - 90.0 / 200.0).abs() < 0.001);
        assert_eq!((clock.end, clock.number), (Some(NOW.after(110.0)), Some(Whole(2))));
    }

    #[test]
    fn a_slow_step_never_looks_done() {
        let slow = run_clock(&read(vec![stage("scout", "running", Some(10.0), Some(900.0), None)], None), NOW);
        assert!(slow.share < 1.0);
        assert_eq!(slow.end, Some(NOW), "about to end, and not before now");
        assert_eq!(run_clock(&read(vec![], Some("clean")), NOW).share, 1.0);
    }

    #[test]
    fn the_first_run_has_nothing_to_go_by() {
        let first = read(
            vec![
                stage("scout", "done", None, Some(60.0), Some(30.0)),
                stage("repair", "running", None, Some(30.0), None),
                stage("verify", "ahead", None, None, None),
                stage("review", "ahead", None, None, None),
            ],
            None,
        );
        let clock = run_clock(&first, NOW);
        assert_eq!((clock.share, clock.end), (0.25, None));
        let states: Vec<_> = clock.steps.iter().map(|step| step.state).collect();
        assert_eq!(states, [StageState::Done, StageState::Running, StageState::Ahead, StageState::Ahead]);
    }
}

mod workflows {
    use super::*;

    fn ids(flows: &[touchstone_core::wire::projects::Workflow]) -> Vec<i64> {
        flows.iter().map(|flow| flow.id.0).collect()
    }

    #[test]
    fn an_old_failure_is_forgotten_once_it_passed() {
        let place = place(json!([workflow(1, "failed", 900.0, true), workflow(2, "passed", 60.0, true)]));
        assert_eq!((ids(&place.latest_workflows), place.failing.len(), place.name.as_str()), (vec![2], 0, "lantern"));
    }

    #[test]
    fn a_pull_request_that_fails_is_no_failure_of_the_project() {
        let mut proposal = workflow(2, "failed", 60.0, true);
        proposal["proposed"] = true.into();
        assert!(place(json!([proposal])).failing.is_empty());
        assert_eq!(ids(&place(json!([workflow(1, "failed", 90.0, true), proposal])).failing), [1]);
    }

    #[test]
    fn the_same_workflow_of_another_repository_hides_nothing() {
        let none = || json!([]);
        let project = project(vec![
            repository("example/app", none(), none(), json!([workflow(1, "failed", 90.0, true)])),
            repository("example/site", none(), none(), json!([workflow(2, "passed", 60.0, true)])),
        ]);
        assert!(project.is_failing && !project.is_busy && project.matters.len() == 1);
    }

    #[test]
    fn a_pinned_action_goes_by_its_name() {
        for (now, shown) in [
            ("Run actions/checkout@3d3c42e5", "actions/checkout"),
            ("Run uv sync", "Run uv sync"),
            ("Mail me@home now", "Mail me@home now"),
            ("", ""),
        ] {
            let mut flow = workflow(1, "running", 1.0, false);
            flow["now"] = now.into();
            assert_eq!(place(json!([flow])).latest_workflows[0].step, shown);
        }
    }

    #[test]
    fn only_one_that_runs_has_an_end_ahead() {
        let of = |state, ended| place(json!([workflow(1, state, 40.0, ended)])).latest_workflows.remove(0);
        assert_eq!(of("running", false).due, Some(NOW.after(60.0)));
        assert_eq!((of("queued", false).due, of("passed", true).due, of("running", false).share), (None, None, None));
    }

    #[test]
    fn steps_are_told_apart_by_what_people_call_them() {
        for (words, activity) in [
            ("Set up job", Some(Activity::Installing)),
            ("Run actions/checkout", Some(Activity::Installing)),
            ("Deploy to production", Some(Activity::Deploying)),
            ("Playwright tests", Some(Activity::Browsing)),
            ("CodeQL", Some(Activity::Scanning)),
            ("Build image", Some(Activity::Packing)),
            ("Unit tests", Some(Activity::Testing)),
            ("Ruff", Some(Activity::Linting)),
            ("Something", None),
        ] {
            assert_eq!(Activity::of(words), activity, "{words}");
        }
    }

    #[test]
    fn jobs_beside_each_other_are_counted() {
        let job = |started: Option<f64>, finished: Option<f64>| {
            json!({"id": 1, "name": "", "state": "passed", "url": URL, "started": started.map(ago),
                   "finished": finished.map(ago), "done": 0, "total": 0, "step": "", "machine": ""})
        };
        let jobs =
            json!([job(Some(90.0), Some(60.0)), job(Some(60.0), None), job(Some(50.0), Some(40.0)), job(None, None)]);
        let jobs: CiJobs = serde_json::from_value(json!({"jobs": jobs, "stages": [], "problem": ""})).unwrap();
        assert_eq!(jobs_at_once(&jobs.jobs.unwrap(), NOW), Whole(2));
    }
}

#[test]
fn an_agent_works_in_several_repositories() {
    let (agents, mut old, mut new) =
        (json!([{"name": "audit", "source": "code"}]), run(vec![], Some("clean")), run(vec![], None));
    (old["id"], old["started"], new["id"]) = ("old".into(), ago(900.0), "new".into());
    let project = project(vec![
        repository("example/app", agents.clone(), json!([old]), json!([])),
        repository("example/site", agents, json!([new]), json!([workflow(1, "passed", 60.0, true)])),
    ]);
    let names: Vec<_> = project.agents.iter().map(|agent| agent.name.as_str()).collect();
    assert_eq!(names, ["audit", "devops"]);
    let work: Vec<_> = project.agents[0].work.iter().map(|work| (work.run.id.as_str(), work.name.as_str())).collect();
    assert_eq!(work, [("new", "site"), ("old", "app")]);
    assert!(!project.agents[1].is_set_up, "GitHub Actions have their place without an agent");
    assert!(project.is_busy && project.going.len() == 1);
}

mod matters {
    use super::*;

    #[test]
    fn what_only_a_person_can_settle_comes_first() {
        let lantern = projects().remove(0);
        assert!(matches!(lantern.matters[0].kind, MatterKind::Decide(_)));
        let holes = lantern.matters.iter().find_map(|matter| match &matter.kind {
            MatterKind::Holes(holes) => Some(holes),
            _ => None,
        });
        assert_eq!(holes.unwrap().iter().map(|hole| hole.package.as_str()).collect::<Vec<_>>(), ["pillow"]);
    }

    #[test]
    fn a_pull_request_whose_checks_fail_is_not_one_to_merge() {
        let of = |checks: &str| {
            let mut body = answer("/v1/projects");
            let pulls = body["projects"][0]["repositories"][0]["pulls"].as_array_mut().unwrap();
            pulls.truncate(1);
            (pulls[0]["decide"], pulls[0]["checks"]) = (false.into(), checks.into());
            projects_of(&body).remove(0).matters
        };
        assert!(of("passed").iter().any(|matter| matches!(matter.kind, MatterKind::Ready(_))));
        assert!(of("failed").iter().any(|matter| matches!(matter.kind, MatterKind::Stuck(_))));
        assert!(
            of("running").iter().all(|matter| matches!(matter.kind, MatterKind::Holes(_) | MatterKind::Failing(_)))
        );
    }

    #[test]
    fn packages_are_counted_apart_from_work() {
        let place = projects().remove(0).repositories.remove(0);
        assert_eq!(place.updates.iter().map(|change| change.number.0).collect::<Vec<_>>(), [58, 55, 52]);
        assert_eq!(place.changes.iter().map(|change| change.number.0).collect::<Vec<_>>(), [63, 60]);
    }

    #[test]
    fn the_holes_of_a_package_are_one_matter() {
        let alert = |package: &str, severity: &str, fixed: &str| json!({"package": package, "severity": severity, "fixed": fixed, "url": URL, "ecosystem": "npm"});
        let place = changed(|development| {
            development["alerts"] = json!([
                alert("ws", "low", "9.2.0"),
                alert("PyJWT", "moderate", "2.9.0"),
                alert("pyjwt", "high", "2.10.1"),
                alert("ws", "low", "")
            ]);
        });
        let told: Vec<_> = place
            .holes
            .iter()
            .map(|hole| (hole.package.as_str(), hole.fixed.as_str(), hole.count.0, hole.is_pressing))
            .collect();
        assert_eq!(told, [("pyjwt", "2.10.1", 2, true), ("ws", "", 2, false)]);
    }

    #[test]
    fn the_weeks_of_all_repositories_are_added_up() {
        let lantern = projects().remove(0);
        assert_eq!((lantern.weeks.len(), lantern.weeks.last().unwrap().commits), (12, Whole(33)));
        let mut body = answer("/v1/projects");
        // One that GitHub has not told of yet takes nothing away.
        body["projects"][0]["repositories"][1]["development"] = Value::Null;
        assert_eq!(projects_of(&body)[0].weeks.last().unwrap().commits, Whole(27));
    }

    #[test]
    fn only_what_has_no_version_yet_is_news() {
        let commits = ["feat: a", "chore(main): release 1.2.0 (#3)", "fix: b"]
            .map(|title| json!({"title": title, "at": ago(0.0), "url": URL}));
        let news = |place: Repository| -> Vec<String> {
            place.development.unwrap().news.into_iter().map(|commit| commit.title).collect()
        };
        let some = changed(|development| {
            development["commits"] = json!(commits);
            development["releases"][0]["since"] = 2.into();
        });
        assert_eq!((some.unreleased, news(some)), (Whole(2), vec!["feat: a".to_owned()]));
        let all = changed(|development| {
            development["commits"] = json!(commits);
            development["releases"] = json!([]);
        });
        assert_eq!(news(all), ["feat: a", "fix: b"]);
    }
}

#[test]
fn a_headline_is_read_in_plain_words() {
    for (title, kind, words) in [
        ("feat(jobs): hide what you lack (#484)", HeadlineKind::Feature, "Hide what you lack"),
        ("fix!: close the file", HeadlineKind::Fix, "Close the file"),
        ("chore: é", HeadlineKind::Upkeep, "É"),
        ("Note: this stays (as it is)", HeadlineKind::Other, "Note: this stays (as it is)"),
    ] {
        let read = headline(title);
        assert_eq!((read.kind, read.words.as_str()), (kind, words));
    }
}

#[test]
fn a_form_is_cut_where_its_parts_are() {
    let pieces = rules_pieces("{type}({scope}): {Odd}");
    let parts: Vec<_> = pieces.iter().map(|piece| (piece.text.as_str(), piece.part.as_deref())).collect();
    assert_eq!(parts, [("{type}", Some("type")), ("(", None), ("{scope}", Some("scope")), ("): {Odd}", None)]);
    assert_eq!(
        rules_example("{root}/{project}/{repo}/{topic}/{new}", "lantern", "web", "~/code"),
        "~/code/lantern/web/remember-items/{new}"
    );
}

mod needs {
    use super::*;

    fn need(on: &str, version: &str, latest: &str) -> Value {
        json!({"repository": "a", "on": on, "to": on, "kind": "package", "name": on, "version": version, "latest": latest, "file": ""})
    }

    fn in_need(name: &str, needs: Value) -> Value {
        json!({"name": name, "repositories": [], "needs": needs})
    }

    #[test]
    fn it_is_behind_only_where_the_latest_is_not_taken() {
        for (version, latest, is_behind) in [
            ("0.8.0", "v0.9.0", true),
            ("v0.9.0", "v0.9.0", false),
            ("^1.4.0", "v1.9.0", false),
            ("^1.4.0", "v2.0.0", true),
            ("^0.4.0", "v0.5.0", true),
            ("~1.4.0", "v1.4.9", false),
            ("~1.4.0", "v1.5.0", true),
            ("v4", "v4.2.0", false),
            ("main", "v1.0.0", false),
            ("1a2b3c4", "v9.0.0", false),
            ("1.0.0", "", false),
        ] {
            let project = in_need("a", json!([need("b", version, latest)]));
            let read = projects_of(&json!({"at": ago(0.0), "projects": [project]})).remove(0);
            assert_eq!(read.needs.unwrap()[0].is_behind, is_behind, "{version} {latest}");
        }
    }

    #[test]
    fn what_is_used_stands_above_its_users() {
        let projects = projects();
        let graph = Graph::new(projects.iter(), &[NeedKind::Package, NeedKind::Image, NeedKind::Source]);
        let row = |name: &str| graph.rows.iter().position(|row| row.iter().any(|each| each == name));
        assert_eq!(graph.edges.len(), 6);
        assert!(graph.edges.iter().all(|edge| row(&edge.to) < row(&edge.from)) && row("pipelines").is_none());
        assert_eq!(Graph::new(projects.iter(), &[NeedKind::Ci]).rows[0], ["pipelines"]);
    }

    #[test]
    fn two_that_use_each_other_are_still_drawn() {
        let both = [in_need("a", json!([need("b", "", "")])), in_need("b", json!([need("a", "", "")]))];
        let read = projects_of(&json!({"at": ago(0.0), "projects": both}));
        assert_eq!(Graph::new(read.iter(), &[NeedKind::Package]).rows.concat().len(), 2);
    }
}

mod outside {
    use super::*;

    fn app(name: &str) -> StoreApp {
        let Some(FeedAnswer::Releases(releases)) = told(Feed::Releases, &answer("/v1/releases")).told else { panic!() };
        releases.apps.into_iter().find(|app| app.name == name).unwrap()
    }

    fn standings(app: &StoreApp) -> Vec<StoreAppStanding> {
        app.way.iter().map(|stop| stop.standing).collect()
    }

    #[test]
    fn tells_how_far_a_version_is() {
        use StoreAppStanding::{Done, Going};
        let lantern = app("Lantern");
        assert_eq!(standings(&lantern), [Done, Done, Done, Going, Done]);
        assert_eq!((lantern.headline.as_ref().unwrap().station, lantern.needs_owner), (StoreAppStation::Review, false));
        assert_eq!((lantern.way[4].version.as_str(), lantern.way[3].version.as_str()), ("2.2", "2.3"));
    }

    #[test]
    fn a_first_version_is_in_no_store() {
        use StoreAppStanding::{Done, None, Waiting};
        let harbour = app("Harbour");
        assert_eq!(standings(&harbour), [Done, Done, Waiting, None, None]);
        assert_eq!(harbour.headline.unwrap().state, "WAITING_FOR_BETA_REVIEW");
    }

    #[test]
    fn what_was_rejected_waits_for_its_owner() {
        let orchard = app("Orchard");
        assert!(orchard.needs_owner && orchard.headline.unwrap().standing == StoreAppStanding::Failed);
    }

    fn cloudflare(change: impl FnOnce(&mut Value)) -> Cloudflare {
        let mut body = answer("/v1/cloudflare");
        change(&mut body);
        match told(Feed::Cloudflare, &body).told {
            Some(FeedAnswer::Cloudflare(it)) => it,
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn what_needs_a_look_at_cloudflare_comes_first() {
        let it = cloudflare(|_| {});
        let alerts: Vec<_> = it.alerts.iter().map(|alert| (alert.kind, alert.name.as_str())).collect();
        assert_eq!(
            alerts,
            [
                (CloudflareAlertKind::Astray, "paper.example"),
                (CloudflareAlertKind::SiteFailing, "harbour.example"),
                (CloudflareAlertKind::WorkerWorse, "harbour-api"),
                (CloudflareAlertKind::WorkerWorse, "harbour-jobs"),
                (CloudflareAlertKind::Passes, "Harbour"),
                (CloudflareAlertKind::CertificateEnds, "harbour.example"),
                (CloudflareAlertKind::Dangling, "harbour.example"),
            ]
        );
        let workers: Vec<_> = it.workers.as_ref().unwrap().iter().map(|worker| worker.name.as_str()).collect();
        assert_eq!(workers[..3], ["harbour-api", "harbour-jobs", "lantern-web"]);
        assert_eq!(it.sites.as_ref().unwrap()[0].name, "paper.example");
        assert_eq!(it.stores.as_ref().unwrap()[0].name, "sessions");
    }

    #[test]
    fn a_few_failures_are_no_alarm_and_a_forgotten_worker_is() {
        let it = cloudflare(|body| {
            let workers = body["workers"].as_array_mut().unwrap();
            workers.retain(|worker| {
                ["harbour-api", "harbour-jobs", "paper-search"].contains(&worker["name"].as_str().unwrap())
            });
            workers[0]["now"] = json!({"requests": 9, "errors": 9});
            workers[1]["now"] = json!({"requests": 100, "errors": 50});
            workers[2]["cost"] = json!(0.8);
            body["sites"] = json!(null);
            body["bills"] = json!(null);
        });
        let kinds: Vec<_> = it.alerts.iter().map(|alert| (alert.kind, alert.name.as_str(), alert.rate)).collect();
        assert_eq!(
            kinds,
            [
                (CloudflareAlertKind::WorkerFailing, "harbour-jobs", 0.5),
                (CloudflareAlertKind::Forgotten, "paper-search", 0.0)
            ]
        );
    }

    #[test]
    fn the_days_of_a_bill_are_told_by_product() {
        let bill = cloudflare(|_| {}).bills.unwrap().remove(0);
        // None is missing, whichever hour the period began.
        assert!((26..=27).contains(&bill.days.len()));
        assert!(bill.money.iter().chain(&bill.requests).all(|one| one.values.len() == bill.days.len()));
        let products: Vec<_> = bill.money.iter().map(|one| one.product.as_str()).collect();
        assert_eq!(products, ["workers", "r2", "containers"]);
        let sum: f64 = bill.money.iter().flat_map(|one| &one.values).sum();
        // Cloudflare charges whole steps, and what is kept as it is today.
        assert!((sum + 5.0 - bill.spent).abs() < 0.5, "{sum} of {}", bill.spent);
        assert_eq!(bill.meters[0].id, "kv-written");
    }

    #[test]
    fn a_project_is_told_what_is_its_own() {
        let it = cloudflare(|_| {});
        let of = |name: &str| it.projects.iter().find(|each| each.name == name).unwrap();
        let lantern = of("lantern");
        let own: f64 = it.workers.iter().flatten().filter(|each| each.project == "lantern").map(|each| each.cost).sum();
        assert!(lantern.cost > own, "its bucket costs as well");
        let uses: Vec<_> = lantern.uses.iter().map(|each| each.meter.as_str()).collect();
        assert!(uses.contains(&"workers-requests") && uses.contains(&"r2-stored"), "{uses:?}");
        // Its database is used by another project too.
        assert!(!uses.contains(&"d1-read") && !of("harbour").uses.iter().any(|each| each.meter == "d1-read"));
        assert!(it.projects.iter().all(|each| each.uses.is_sorted_by(|a, b| a.share >= b.share)));
    }

    #[test]
    fn only_another_version_can_run_again() {
        let mut body = answer("/v1/cloudflare/workers/w1");
        let feed = || Feed::CloudflareWorker { id: "w1".into() };
        let back = |body: &Value| match told(feed(), body).told {
            Some(FeedAnswer::CloudflareWorker(it)) => it.deploys.iter().map(|it| it.can_return).collect::<Vec<_>>(),
            other => panic!("{other:?}"),
        };
        body["deploys"][2]["version"] = body["deploys"][0]["version"].clone();
        assert_eq!(back(&body)[..4], [false, true, false, true]);
        body["deploys"][0]["is_split"] = json!(true);
        assert!(back(&body).iter().all(|can| !can));
    }

    #[test]
    fn a_website_somebody_may_not_read_is_shut() {
        let Some(FeedAnswer::Websites(websites)) = told(Feed::Websites, &answer("/v1/search")).told else { panic!() };
        let shut: Vec<_> =
            websites.sites.iter().filter(|site| site.readable.as_ref().is_some_and(|it| it.is_shut)).collect();
        assert_eq!(shut.iter().map(|site| site.host.as_str()).collect::<Vec<_>>(), ["website.example"]);
    }
}

#[test]
fn usage_adds_up_and_keeps_days_without_any() {
    let row = |day: &str, model: &str, tokens: i64, cost: Option<f64>| {
        json!({"day": day, "provider": "claude", "model": model, "project": "", "messages": 1, "fresh": 0,
               "cached": tokens, "written": 0, "out": 0, "cost": cost})
    };
    let rows =
        [row("2026-12-30", "a", 10, Some(1.0)), row("2027-01-01", "b", 30, None), row("2027-01-01", "a", 5, Some(2.0))];
    let body = json!({"days": 4, "as_of": "", "is_reading": false, "since": null, "rows": rows, "efforts": []});
    let Some(FeedAnswer::Usage(usage)) = told(Feed::Usage { days: Whole(4) }, &body).told else { panic!() };
    let sums = usage.sums;
    assert_eq!(sums.calendar, ["2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01"]);
    let models: Vec<_> = sums.models.iter().map(|sum| (sum.id.as_str(), sum.tokens.0, sum.cost)).collect();
    assert_eq!(models, [("b", 30, 0.0), ("a", 15, 3.0)]);
    assert_eq!(sums.models[1].day_tokens, [0.0, 10.0, 0.0, 5.0]);
    assert_eq!((sums.cost, sums.cached_share, usage.is_empty), (3.0, Some(1.0), false));
}
