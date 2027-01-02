//! The graph of a workflow run.
mod common;

use common::{NOW, answer, reply};
use serde_json::{Value, json};
use touchstone_core::question::{Question, question_request, read_job_log, read_jobs, read_steps};
use touchstone_core::wire::basic::Whole;
use touchstone_core::wire::projects::{CiGraph, CiJobState, CiLogKind, CiNode};

fn at(seconds: f64) -> Value {
    serde_json::to_value(NOW.after(seconds)).unwrap()
}

/// Stages as name, needs, the usual seconds, and jobs as state, beginning and end.
type Told<'a> = (&'a str, &'a [&'a str], Option<f64>, &'a [(&'a str, Option<f64>, Option<f64>)]);

fn graph(stages: &[Told]) -> CiGraph {
    let (mut jobs, mut made) = (Vec::new(), Vec::new());
    for (name, needs, usual, own) in stages {
        let first = jobs.len();
        for (state, started, finished) in *own {
            jobs.push(json!({"id": jobs.len(), "name": name, "state": state, "url": "https://github.com",
                "started": started.map(at), "finished": finished.map(at), "done": 1, "total": 4, "step": "", "machine": ""}));
        }
        let ids: Vec<usize> = (first..jobs.len()).collect();
        made.push(json!({"key": name, "name": name, "needs": needs, "legs": [], "jobs": ids, "environment": "", "usual": usual}));
    }
    read_jobs(reply(&json!({"at": at(0.0), "jobs": jobs, "stages": made, "problem": ""}))).unwrap().graph
}

fn node<'a>(graph: &'a CiGraph, key: &str) -> &'a CiNode {
    graph.nodes.iter().find(|node| node.key == key).unwrap()
}

#[test]
fn what_waits_stands_behind_what_it_waits_for_and_says_when() {
    let found = graph(&[
        ("lint", &[], Some(20.0), &[("passed", Some(-100.0), Some(-80.0))]),
        ("test", &[], Some(150.0), &[("running", Some(-100.0), None)]),
        ("build", &["lint"], Some(30.0), &[("passed", Some(-80.0), Some(-50.0))]),
        ("deploy", &["lint", "build", "test"], Some(40.0), &[]),
    ]);
    let columns: Vec<i64> = found.nodes.iter().map(|node| node.column.0).collect();
    assert_eq!((columns, found.columns), (vec![0, 0, 1, 2], Whole(3)));
    // That the last one waits for the first follows from what is between them.
    assert_eq!(found.lines.len(), 3);
    let deploy = node(&found, "deploy");
    assert_eq!(deploy.state, CiJobState::Planned);
    assert_eq!((deploy.started, deploy.due), (Some(NOW.after(50.0)), Some(NOW.after(90.0))));
    assert_eq!(found.due, Some(NOW.after(90.0)));
    // The tests decide how long it takes, and not the longer way.
    let deciding: Vec<&str> = found.nodes.iter().filter(|node| node.decides).map(|node| node.key.as_str()).collect();
    assert_eq!(deciding, ["test", "deploy"]);
    assert_eq!(found.lines.iter().filter(|line| line.decides).count(), 1);
}

#[test]
fn where_the_usual_time_is_not_known_nothing_is_foretold() {
    let found = graph(&[("a", &[], None, &[("running", Some(-10.0), None)]), ("b", &["a"], Some(5.0), &[])]);
    assert_eq!((node(&found, "b").started, node(&found, "b").due, found.due), (None, None, None));
    let waits = graph(&[("a", &[], Some(9.0), &[("waiting", None, None)]), ("b", &["a"], Some(5.0), &[])]);
    assert_eq!((waits.due, node(&waits, "a").due), (None, None));
}

#[test]
fn a_matrix_is_as_its_jobs_are_together() {
    let of = |jobs: &[(&str, Option<f64>, Option<f64>)]| {
        let found = graph(&[("m", &[], None, jobs)]);
        (found.nodes[0].state, found.nodes[0].finished.is_some())
    };
    let (began, ended) = (Some(-50.0), Some(-10.0));
    assert_eq!(of(&[("passed", began, ended), ("queued", None, None)]), (CiJobState::Running, false));
    assert_eq!(of(&[("failed", began, ended), ("running", began, None)]), (CiJobState::Running, false));
    assert_eq!(of(&[("failed", began, ended), ("passed", began, ended)]), (CiJobState::Failed, true));
    assert_eq!(of(&[("queued", None, None)]), (CiJobState::Queued, false));
}

#[test]
fn a_run_that_is_over_left_out_what_never_came() {
    let found = graph(&[("a", &[], None, &[("failed", Some(-9.0), Some(-5.0))]), ("b", &["a"], Some(3.0), &[])]);
    assert_eq!((node(&found, "b").state, node(&found, "b").started, found.due), (CiJobState::Skipped, None, None));
}

#[test]
fn stages_that_wait_for_each_other_do_not_stop_it() {
    let found = graph(&[("a", &["b"], None, &[]), ("b", &["a"], None, &[])]);
    assert_eq!(found.nodes.len(), 2);
}

#[test]
fn sixty_jobs_stand_apart_from_each_other() {
    let told = read_jobs(reply(&answer("/v1/repositories/example/pipelines/workflows/60/jobs"))).unwrap();
    let nodes = &told.graph.nodes;
    for (index, one) in nodes.iter().enumerate() {
        for other in &nodes[index + 1..] {
            assert!(one.column != other.column || (one.row - other.row).abs() >= 1.0, "{} {}", one.name, other.name);
        }
        assert!(one.row >= 0.0 && one.row + 1.0 <= told.graph.rows);
    }
    assert!(told.graph.due.is_some_and(|due| due.0 > NOW.0));
}

#[test]
fn a_job_is_asked_for_by_itself() {
    let place = || "example/harbour".to_owned();
    let (run, job) = (Whole(11), Whole(11004));
    let steps = question_request(Question::Steps { repository: place(), run, job }).path;
    let log = |before, after| question_request(Question::JobLog { repository: place(), run, job, before, after }).path;
    assert_eq!(steps, "v1/repositories/example/harbour/workflows/11/jobs/11004");
    assert_eq!(log(Some(Whole(212)), None), format!("{steps}/log?before=212"));
    let told = read_steps(reply(&answer(&format!("/{steps}")))).unwrap();
    assert!(told.steps.iter().any(|step| step.state == CiJobState::Failed));
    let lines = read_job_log(reply(&answer(&format!("/{}", log(None, None))))).unwrap().lines;
    assert!(lines.iter().any(|line| line.kind == CiLogKind::Error));
}
