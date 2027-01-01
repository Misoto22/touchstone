# Rewrite around an evidence kernel

Status: **proposed**. Nothing here is implemented on `main`. It decides the question
on which `feat(core)/rewrite` is paused.

## Problem

Touchstone's promise is that a change written by an unattended agent can be trusted
enough to review. In 0.3.1 most of the code does something else:

| Part | Lines |
| --- | --- |
| `hosted/` (workflow, encrypted snapshots, GitHub App setup) | 4,480 |
| `profiles/` (stack detection) | 1,764 |
| `scheduling/` (launchd, systemd, due slots) | 1,217 |
| `config.py`, `config_v2.py`, `migrate.py`, `doctor.py`, `fleet.py`, `harnesses.py` | 3,832 |
| `nodes/` (audit, classify, review, publish) | 1,059 |
| All of `src/` | 18,395 |

Three gaps follow.

1. **No evidence that a finding is true.** `main` runs the project's checks on the
   change, but never shows that the reported defect existed.
2. **The model session is opaque.** It runs inside a vendor CLI. Codex reports no
   cost, a blocked session is recognised by matching transcript text, and path limits
   differ by vendor. The run in #105 suggests that the operator's personal
   instructions also reached the reviewer.
3. **No measure of the whole.** #105 grades the reviewer alone, and its 16 cases
   already score full marks, so it cannot show an improvement.

## Principle

> A model makes claims. A program makes evidence. Only evidence moves a change forward.

Each part below exists to produce evidence, to keep it honest, or to measure it. A
part that does none of these is removed.

## Shape

```mermaid
flowchart LR
  subgraph entry [Entry points]
    audit[touchstone audit]
    prove[touchstone prove]
    mcp[MCP server]
  end
  subgraph pipeline [Pipeline]
    propose --> reproduce --> verify --> review --> publish
  end
  audit --> propose
  prove --> reproduce
  mcp --> reproduce
  propose --> engine[Engine port]
  review --> engine
  engine --> native[Native agent loop]
  engine --> cli[Claude and Codex CLIs]
  reproduce --> sandbox[Sandbox port]
  verify --> sandbox
  native --> sandbox
  publish --> forge[GitHub]
  pipeline --> journal[(Journal, SQLite)]
  journal --> recall[Recall of past findings]
  recall --> propose
  pipeline --> traces[OpenTelemetry]
  evals[Evals] --> pipeline
```

`prove` is the new public primitive. It takes a base commit, a patch and named tests,
and returns evidence. The patch can come from Touchstone, another agent or a person.
`audit` is then one producer of patches and not the whole product.

```text
src/touchstone/
├── domain/      records, policy, outcomes; no input or output
├── pipeline/    step order and the steps
├── engines/     Engine port; claude_cli, codex_cli, native
├── agent/       the native loop: model, tools, context, budget
├── sandbox/     Sandbox port; container implementation
├── journal/     runs, steps, findings; recall over findings
├── telemetry/   spans and their export
├── evals/       cases, graders, statistics, report
└── interfaces/  cli, mcp, action
```

Imports point towards `domain`. A test enforces the direction.

## Decisions

### 1. A plain journaled pipeline, without LangGraph

The steps form a line with early exits. The draft stores the state after each step in
SQLite and resumes at the next, in about 60 lines. The wait for a person happens on
the pull request, so no process or graph thread has to stay suspended.

Rejected: keeping LangGraph. Its interrupt repeats a node from its first line, which
is why 0.3.1 splits `park` from `await_person`, and its checkpoints are what hosted
snapshots must encrypt and carry. Reconsider when steps need dynamic fan-out.

### 2. Proof has grades

Failing before the fix and passing after it shows that the change alters behaviour. It
does not show that the old behaviour was wrong. A test that imports a helper which the
fix adds also fails first and passes later: pytest exits with 1 when that import is
inside the test function, and the draft counts exit code 1 as a valid failure.

| Grade | Meaning | Effect |
| --- | --- | --- |
| `behavioural` | An assertion failed on the old code and passes on the new | May be offered as ready |
| `structural` | The old code failed for another reason, such as a missing name | A person decides |
| `unproven` | No test, the test could not run, or repeated runs disagreed | A person decides |
| `refuted` | The test passes without the fix, or fails with it | Discarded |

The grade comes from the test runner's JUnit report. Without a report the best grade is
`structural`. Each side runs three times, so that a flaky test cannot prove anything.
The reviewer then answers the one question a program cannot: is the asserted behaviour
what this project promises?

### 3. Project code runs in a sandbox

Tests written by a model are untrusted code. Filtering environment variables is not
isolation: a process that can read the real home directory can read stored logins. The
draft passes the real `HOME` to project commands, where 0.3.1 substitutes a temporary
one, so the draft as it stands would weaken TOUCH-SEC-001.

`Sandbox.run(tree, argv, limits)` mounts only the tree, has no network after setup, and
limits time, memory and processes. The first implementation uses a container (Docker
Desktop, OrbStack or Colima on macOS; Docker on Linux and Actions). Without one, the
run is `blocked`; it never falls back to the host.

### 4. A native agent loop behind the engine port

The loop gives the three things a CLI hides: what each call cost, what the model saw,
and which tool calls were refused.

- **Tools**: `read`, `search`, `list`; the author also gets `edit` and `run_tests`.
  Each has a typed schema and runs in the sandbox. There is no general shell.
- **Context**: a fixed budget. Large tool results are stored and replaced by a
  reference; older turns are summarised; the brief and open claims are never dropped.
- **Limits**: steps, tokens, cost and time. Reaching one is a named outcome.
- **Untrusted text**: repository content is always marked as data. Safety does not
  depend on the model obeying that, because its tools cannot publish, reach the network
  or leave the tree.

The reviewer moves first, since it only reads. The author moves only if the evals show
it is no worse than the CLI. The CLI engines stay, because they work with a
subscription login and the native loop needs an API key.

Rejected: an agent framework. The loop is small, and its behaviour is what we measure.

### 5. Recall over past findings, starting with full-text search

0.3.1 suppresses duplicates by normalised title, so a reworded title passes. The
author will instead receive the past findings nearest to the files and claim in hand,
with their fate and reason. Start with SQLite FTS5. Add embeddings only if they improve
recall at 5 on a labelled set of duplicates. Source code is found with `search` and
`read`, not through a vector index that goes stale with each commit.

### 6. Evals decide, not impressions

| Layer | Question | Cases |
| --- | --- | --- |
| Reviewer | Does it approve bad changes or reject good ones? | #105, plus harder ones |
| End to end | Does it find a planted defect, and stay quiet on clean code? | Real fixes, reversed; the original test stays hidden |
| Production | Did people merge it, and if not, why? | Closed pull requests become new cases |

Report these separately: planted defects found, false proposals on clean code, wrong
approvals, and cost per proven finding. Never combine them into one score. Resample by
case, since repeated trials of one case are not independent. Compare versions on the
same cases, and hold out a set that nobody tunes on. Reversed public fixes may be in a
model's training data, so record each fix's date and report recent ones apart.

Pull requests replay recorded model answers at no cost. Live runs are started by hand
or on a schedule, with a spending limit.

### 7. Traces use OpenTelemetry

One trace per run, one span per step, model call and tool call, with tokens, cost,
duration, brief digest and outcome. Names follow the OpenTelemetry generative AI
conventions. Prompts and outputs are left out unless enabled, since they hold source
code. The exporter is an optional dependency; the journal stays the local record.

### 8. Four hosted jobs, one credential each

| Job | Steps | Credential |
| --- | --- | --- |
| Propose | observe, propose | Model key |
| Prove | reproduce, verify | None |
| Review | review | Model key |
| Publish | publish | GitHub App token |

Jobs pass the candidate by digest. Findings are rebuilt from Touchstone's own pull
requests, so encrypted state snapshots are no longer needed.

### 9. An MCP server with read and prove only

It exposes `prove_change`, `list_findings` and `get_evidence`, so that a coding agent
can have its own patch tested before it claims success. It cannot publish.

## Removed

LangGraph, stack profiles and generated configuration, schema migration, fleet sync,
SSH execution, launchd and systemd management, encrypted snapshots, App setup in the
browser, harness resolution and auto-merge. A project states its setup, test and check
commands in `touchstone.toml`. Scheduling is left to Actions cron or the system's own
scheduler calling `touchstone audit`.

This breaks the 0.3 configuration and Action inputs. 0.3.1 stays on PyPI for pinned
users. `TOUCH-ARCH-001`, `TOUCH-CONF-001` and `TOUCH-GATE-001` describe removed parts
and have to be amended, at their source, before the rewrite merges.

## Order of work

| Step | Delivers | Done when |
| --- | --- | --- |
| 1. Kernel | The draft, the sandbox, proof grades, `touchstone prove` | A test that only imports a new helper is graded `structural`; a test that reads the home directory finds nothing |
| 2. Evals | End-to-end cases and a baseline with the Claude CLI | The baseline is below full marks and two runs of it agree within their interval |
| 3. Native reviewer | The loop, read-only tools, context budget | Wrong approvals are no higher than the baseline, and every call has a cost |
| 4. Traces and recall | OpenTelemetry export, FTS5 recall | A failed run can be explained from its trace alone; fewer duplicates than title matching |
| 5. Interfaces | Four-job workflow, MCP server, 0.4.0 | A pilot repository gets a pull request with full evidence |
| 6. Native author | `edit` and `run_tests` | Adopted only if no worse than the CLI on step 2's held-out cases |

Steps land on one integration branch. It replaces the old code when step 5 is done, and
no compatibility layer is kept. Budget: under 5,000 lines in `src/`.

## Not planned

Fine-tuning, a vector database, Kubernetes, a web dashboard and a hosted service. None
of them produces or measures evidence at this size.
