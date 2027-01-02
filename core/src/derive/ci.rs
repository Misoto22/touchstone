//! The graph of a workflow run: what stands where, when each is likely done, and what decides that.
use std::collections::HashMap;

use super::{Settle, order};
use crate::wire::basic::{Time, Whole};
use crate::wire::projects::{CiGraph, CiJob, CiJobState, CiJobs, CiLine, CiNode, CiStage};

/// How often the columns are put in order by their neighbours. More changes hardly anything.
const SWEEPS: usize = 4;

impl Settle for CiJobs {
    fn settle(&mut self) {
        if let Some(jobs) = &self.jobs {
            let now = self.at.unwrap_or_default();
            self.graph = graph(jobs, &self.stages, now);
        }
    }
}

impl CiJobState {
    /// It may still become something else.
    pub(crate) fn is_open(self) -> bool {
        matches!(self, CiJobState::Planned | CiJobState::Waiting | CiJobState::Queued | CiJobState::Running)
    }
}

fn graph(jobs: &[CiJob], stages: &[CiStage], now: Time) -> CiGraph {
    let by_id: HashMap<i64, &CiJob> = jobs.iter().map(|job| (job.id.0, job)).collect();
    let place: HashMap<&str, usize> =
        stages.iter().enumerate().map(|(index, stage)| (stage.key.as_str(), index)).collect();
    let needs: Vec<Vec<usize>> = stages
        .iter()
        .map(|stage| stage.needs.iter().filter_map(|need| place.get(need.as_str()).copied()).collect())
        .collect();
    let turns = turns(&needs);
    let mut columns = vec![0; stages.len()];
    for &index in &turns {
        columns[index] = needs[index].iter().map(|&need| columns[need] + 1).max().unwrap_or(0);
    }
    let is_over = !jobs.iter().any(|job| job.state.is_open());
    let mut nodes: Vec<CiNode> = stages
        .iter()
        .zip(&columns)
        .map(|(stage, &column)| {
            let own: Vec<CiJob> = stage.jobs.iter().filter_map(|id| by_id.get(&id.0)).map(|&job| job.clone()).collect();
            node(stage, own, column, is_over && !jobs.is_empty())
        })
        .collect();
    // Where all are done that one waits for, GitHub has only not named it yet.
    let decided = foresee(&mut nodes, &needs, &turns, now);
    let reduced = reduced(&needs, &turns);
    let rows = place_rows(&mut nodes, &reduced, &columns);
    let lines = reduced
        .iter()
        .enumerate()
        .flat_map(|(to, before)| before.iter().map(move |&from| (from, to)))
        .map(|(from, to)| CiLine {
            from: Whole(from as i64),
            to: Whole(to as i64),
            decides: decided.windows(2).any(|pair| pair == [to, from]),
        })
        .collect();
    let all_known = nodes.iter().all(|node| node.finished.is_some() || node.due.is_some() || !node.state.is_open());
    let ends = nodes.iter().filter_map(|node| node.due).max_by(|one, other| order(one.0, other.0));
    CiGraph {
        columns: Whole(columns.iter().max().map_or(0, |last| last + 1) as i64),
        rows,
        due: ends.filter(|_| all_known && !is_over),
        nodes,
        lines,
    }
}

/// Each after those it waits for. What waits for itself comes last, in the order of the file.
fn turns(needs: &[Vec<usize>]) -> Vec<usize> {
    let mut done = vec![false; needs.len()];
    let mut turns = Vec::with_capacity(needs.len());
    loop {
        let ready: Vec<usize> =
            (0..needs.len()).filter(|&index| !done[index] && needs[index].iter().all(|&need| done[need])).collect();
        if ready.is_empty() {
            break;
        }
        for index in ready {
            done[index] = true;
            turns.push(index);
        }
    }
    turns.extend((0..needs.len()).filter(|&index| !done[index]));
    turns
}

fn node(stage: &CiStage, jobs: Vec<CiJob>, column: usize, is_over: bool) -> CiNode {
    let state = state_of(&jobs, is_over);
    let over = jobs.iter().filter(|job| !job.state.is_open()).count();
    let begun: f64 = jobs
        .iter()
        .filter(|job| job.state == CiJobState::Running && job.total.0 > 0)
        .map(|job| job.done.0 as f64 / job.total.0 as f64)
        .sum();
    CiNode {
        key: stage.key.clone(),
        name: stage.name.clone(),
        state,
        column: Whole(column as i64),
        row: 0.0,
        started: jobs.iter().filter_map(|job| job.started).min_by(|one, other| order(one.0, other.0)),
        finished: jobs
            .iter()
            .filter_map(|job| job.finished)
            .max_by(|one, other| order(one.0, other.0))
            .filter(|_| !state.is_open()),
        share: if jobs.is_empty() { 0.0 } else { (over as f64 + begun) / jobs.len() as f64 },
        jobs,
        legs: stage.legs.clone(),
        environment: stage.environment.clone(),
        due: None,
        usual: stage.usual,
        decides: false,
    }
}

/// Of several, what matters most: what goes on before what went wrong, and that before what went well.
fn state_of(jobs: &[CiJob], is_over: bool) -> CiJobState {
    use CiJobState::{Cancelled, Failed, Passed, Planned, Queued, Running, Skipped, Unstarted, Waiting};
    let has = |state: CiJobState| jobs.iter().any(|job| job.state == state);
    if jobs.is_empty() {
        return if is_over { Skipped } else { Planned };
    }
    let is_open = jobs.iter().any(|job| job.state.is_open());
    if has(Running) || (is_open && jobs.iter().any(|job| !job.state.is_open())) {
        return Running;
    }
    [Waiting, Queued, Failed, Unstarted, Cancelled, Passed, Skipped]
        .into_iter()
        .find(|&state| has(state))
        .unwrap_or(CiJobState::Other)
}

/// When each begins and ends if all take as long as usual, and the way through that takes longest, from its end.
fn foresee(nodes: &mut [CiNode], needs: &[Vec<usize>], turns: &[usize], now: Time) -> Vec<usize> {
    // In steps, for a guess that moves with each answer would have the whole picture made again.
    let soon = (now.0 / 5.0).ceil() * 5.0;
    // Where the usual time is not known it is left out, and then what follows is not told.
    let mut ends: Vec<(f64, bool)> = vec![(0.0, false); nodes.len()];
    for &index in turns {
        let node = &mut nodes[index];
        let (before, is_sure) = needs[index]
            .iter()
            .map(|&need| ends[need])
            .fold((0.0_f64, true), |all, one| (all.0.max(one.0), all.1 && one.1));
        ends[index] = match (node.state.is_open(), node.started, node.finished, node.usual) {
            (false, _, Some(finished), _) => (finished.0, true),
            // It did nothing, so that who waits for it waits for those before.
            (false, ..) => (before, true),
            (true, Some(started), _, usual) => (
                (started.0 + usual.unwrap_or_default()).max(soon),
                usual.is_some() && node.state != CiJobState::Waiting,
            ),
            (true, None, _, usual) => {
                let begins = before.max(soon);
                // Nobody knows when somebody approves it.
                let is_sure = is_sure && node.state != CiJobState::Waiting;
                if is_sure {
                    node.started = Some(Time(begins));
                }
                (begins + usual.unwrap_or_default(), is_sure && usual.is_some())
            }
        };
        if node.state.is_open() && ends[index].1 {
            node.due = Some(Time(ends[index].0));
        }
    }
    let counts = |index: &usize| nodes[*index].state != CiJobState::Skipped;
    let latest = |all: &mut dyn Iterator<Item = usize>| {
        all.filter(|index| counts(index)).max_by(|&one, &other| order(ends[one].0, ends[other].0))
    };
    let mut way: Vec<usize> = Vec::new();
    let mut next = latest(&mut (0..nodes.len()));
    while let Some(index) = next.filter(|index| !way.contains(index)) {
        way.push(index);
        next = latest(&mut needs[index].iter().copied());
    }
    // One alone decides nothing that is not plain to see.
    if way.len() > 1 {
        way.iter().for_each(|&index| nodes[index].decides = true);
    }
    way
}

/// What each waits for, without what follows from the rest.
fn reduced(needs: &[Vec<usize>], turns: &[usize]) -> Vec<Vec<usize>> {
    let mut above: Vec<Vec<bool>> = vec![vec![false; needs.len()]; needs.len()];
    for &index in turns {
        for &need in &needs[index] {
            let further = above[need].clone();
            above[index].iter_mut().zip(further).for_each(|(mine, theirs)| *mine |= theirs);
            above[index][need] = true;
        }
    }
    needs
        .iter()
        .map(|own| {
            let mut kept: Vec<usize> = own
                .iter()
                .copied()
                .filter(|&need| !own.iter().any(|&other| other != need && above[other][need]))
                .collect();
            kept.dedup();
            kept
        })
        .collect()
}

/// Puts those of a column beside what they belong to, and says how tall all of it is.
fn place_rows(nodes: &mut [CiNode], needs: &[Vec<usize>], columns: &[usize]) -> f64 {
    let last = columns.iter().max().map_or(0, |last| last + 1);
    let mut followed: Vec<Vec<usize>> = vec![Vec::new(); nodes.len()];
    for (index, before) in needs.iter().enumerate() {
        before.iter().for_each(|&need| followed[need].push(index));
    }
    let mut stacks: Vec<Vec<usize>> = vec![Vec::new(); last];
    for (index, &column) in columns.iter().enumerate() {
        stacks[column].push(index);
    }
    let mut rows = vec![0.0; nodes.len()];
    for stack in &stacks {
        stack.iter().enumerate().for_each(|(at, &index)| rows[index] = at as f64);
    }
    let middle = |beside: &[usize], rows: &[f64]| {
        (!beside.is_empty()).then(|| beside.iter().map(|&each| rows[each]).sum::<f64>() / beside.len() as f64)
    };
    for sweep in 0..SWEEPS {
        let is_forth = sweep % 2 == 0;
        for step in 0..last {
            let stack = &mut stacks[if is_forth { step } else { last - 1 - step }];
            let wished: HashMap<usize, f64> = stack
                .iter()
                .map(|&index| {
                    let beside = if is_forth { &needs[index] } else { &followed[index] };
                    (index, middle(beside, &rows).unwrap_or(rows[index]))
                })
                .collect();
            stack.sort_by(|one, other| order(wished[one], wished[other]));
            let mut free = f64::NEG_INFINITY;
            for &index in stack.iter() {
                rows[index] = wished[&index].max(free);
                free = rows[index] + 1.0;
            }
            // What had to give way did so downwards. Half of that is taken back by all.
            let moved = stack.iter().map(|index| rows[*index] - wished[index]).sum::<f64>() / stack.len().max(1) as f64;
            stack.iter().for_each(|&index| rows[index] -= moved);
        }
    }
    let top = rows.iter().copied().fold(f64::INFINITY, f64::min);
    let mut tallest = 0.0_f64;
    for (node, row) in nodes.iter_mut().zip(rows) {
        // Whole quarters, so that what is nearly straight is straight.
        node.row = ((row - top) * 4.0).round() / 4.0;
        tallest = tallest.max(node.row + 1.0);
    }
    tallest
}
