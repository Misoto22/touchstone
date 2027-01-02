# Context

The words this project uses, and where each thing lives.

## Words

- **Run**: one pass through the graph for one loop. Ends with an *outcome*.
- **Loop**: a named thing to look for, `[loop.*]` in the configuration.
- **Suspect**: a place a scout named. Nobody has checked it.
- **Finding**: one defect as its author describes it. A claim, never evidence.
- **Candidate**: the fix, as a patch against one commit. Steps exchange this, not a directory.
- **Proof**: what a program established by running the finding's test on both versions. *Refuted* means tested and false; *unproven* means not tested.
- **Review**: a verdict by a session that did not write the change.
- **Concern**: a reason to involve a person. None means a ready pull request, any means a draft.
- **Attempt**: one author session for a finding. Later attempts start from the last candidate and get the evidence against it.
- **Desk**: what one session's tools need, as data that another process can read.
- **Channel**: how a request arrives: a person at a `terminal`, a program `unattended`, another assistant over `mcp`, or the phone `app`.
- **Adopted project**: one whose checkout and settings this machine keeps, with nothing in the project itself.
- **Agent**: one *session*. A model with one role, its instructions, its tools, a desk of its own and limits, which chooses its next step itself until it hands in one report of a fixed form. There are three: scout, author, reviewer. Everything else is a program. The app calls a loop an agent, because that is what its reader sees at work.
- **Project**: what a person calls one thing, in one repository or several. Only the service and the app know it; a run works in one repository.
- **Task**: what a person asked for in words. Its run has the loop `task` and no scout.
- **Source**: where a loop finds its work: the `code`, or `checks` that fail on the default branch.
- **Development**: how a repository comes along, as GitHub has it: release, commits, pull requests, milestones, issues, known holes.
- **Follow-up**: a run about a pull request that is open already, because its checks or a person objected.
- **Stage**: one step as the app shows it: done, running, ahead, failed or skipped.
- **Coverage**: which files a loop has searched, in which version.
- **Rehearsal**: a run that does everything except publish.

## Outcomes

| Outcome | Meaning |
| --- | --- |
| `proposed` | A pull request is ready for merge review |
| `waiting` | A draft waits for `touchstone answer` |
| `clean` | Nothing to fix was found |
| `duplicate` | The finding was raised before, or its code is in an open pull request |
| `refuted`, `failed` | The fix did not prove itself, or broke the checks, in every attempt |
| `full` | Enough pull requests wait; no model ran |
| `broken` | The project's own tests fail on the default branch, so that no repair could be proven; no model ran |
| `paused` | The usage limit was reached; `resume` continues |
| `rehearsed` | A rehearsal got as far as publishing |
| `stopped`, `inconclusive`, `blocked` | A session failed, left nothing usable, or setup failed |
| `closed`, `stale` | A person declined, or the pull request changed before approval |
| `kept` | A follow-up found that nothing should change, and said why |
| `superseded` | A later follow-up changed the pull request this run waited for |
| `forbidden` | The change did something that no model may do, and was thrown away |
| `error` | Git, GitHub, the sandbox or the embedding server failed; `resume` continues |

## Modules

| Module | Owns |
| --- | --- |
| `graph` | The order of the steps, retries, waiting for a person |
| `steps/` | One file per step. Each takes a state and returns an update and a record |
| `toolbox`, `toolserver` | The model's tools and their limits; serving them over MCP |
| `sandbox` | Where project code runs |
| `workspace` | Clean trees, patches, commits |
| `memory`, `history` | Search over the past; whether a finding is new |
| `permissions` | What models may do with files and tools, and who may start, publish and decide |
| `audit` | The log of what was allowed and refused |
| `policy` | Which changes need a person |
| `journal`, `trace` | The record of runs; the same as OpenTelemetry spans |
| `forge` | Pull requests through `gh` |
| `conversation` | What people and checks said on a pull request, and what of it is new |
| `coverage` | Which files were searched, and where to begin |
| `results` | What each loop came to, and what it used |
| `progress` | How far each run is, as records for whoever watches |
| `actions` | What GitHub says of a repository, asked for only while somebody looks, and kept |
| `ci_plan`, `ci_jobs`, `ci_log`, `ci_files`, `ci_faults` | What a run is made of and what it wrote; what a workflow does; why one failed and who can help |
| `ci_briefs`, `ci_agents` | What an agent is told about the CI, and the sessions that take something of it |
| `ci_deploys`, `ci_deeds`, `ci_pages` | What can be deployed and how; doing so, running again and approving; both over HTTP |
| `development`, `icons` | Reading a repository's development from one answer; finding its icon |
| `serving` | All of it over HTTP for the phone app, and the tasks that it sets |
| `runner` | Starting, resuming, answering, exporting; one run at a time |
| `engines/`, `choices`, `providers` | One program for each maker of models; who works, and what is left of each subscription |
| `studios/` | Where pictures are made: ComfyUI on the machines, fal.ai, a gateway, Antigravity; what was made, and the keys |
| `usage`, `usage_log`, `prices` | Tokens by model and machine, and what they would cost at the API |
| `subjects` | What each agent looks for in a project |
| `upgrading` | Merging what Dependabot proposes, on checks alone |
| `relations`, `parts`, `deployed` | Which repositories use which; what one is made of; where it runs |
| `storefront` | How far each app is in TestFlight, App Review and the store, through `asc` |
| `search`, `readable` | How websites are found in Google and its AI answers; who may read them |
| `outside`, `links`, `kept` | Both over HTTP; which project an app or website belongs to; the last answers, renewed behind them |
| `stewards`, `conventions`, `reporting` | A report on a project's sessions; where checkouts lie and how things are named; both over HTTP |
| `control/` | The machines, simulators, builds, sessions and CI that the app may control, as `machines.toml` says |
| `adopting`, `machine`, `watching` | Projects with settings on this machine; where those are kept; going round all of them |
| `briefs/` | The instructions given to each role |
| `evaluation/` | Cases with a known answer, and measuring models on them |
| `console`, `cli`, `onboarding`, `service` | MCP for other assistants, the command line, `init` and `doctor`, the system service |

## State

Everything is under `~/.local/state/touchstone/<owner>--<name>/`, or `TOUCHSTONE_STATE`: `journal.sqlite` (runs, steps, calls, findings, waiting tasks, what runs at the moment, the use of the subscription, search index, coverage, audit log), `checkpoints.sqlite` (LangGraph), `trees/` (temporary clones) and `lock`.
