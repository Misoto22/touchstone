# Touchstone

<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/brand/touchstone-readme-hero-dark.png">
  <img src="assets/brand/touchstone-readme-hero.png" alt="Touchstone" width="900">
</picture>

<br />

**Finds a defect in your repository, proves it with a test, and offers the fix as a pull request**

[![Python 3.15+](https://img.shields.io/badge/Python_3.15%2B-3776AB?logo=python&logoColor=white)](https://www.python.org/)
[![PyPI](https://img.shields.io/pypi/v/touchstone-agent)](https://pypi.org/project/touchstone-agent/)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](https://github.com/Misoto22/touchstone/blob/main/LICENSE)

</div>

---

Models are good at suspecting defects and poor at knowing when they are wrong. Touchstone lets a model search and repair, and then has a program decide whether the claim holds: the model's own test must **fail without the fix and pass with it**, on clean copies of the repository. A second session, which did not write the change, reviews it. A person merges.

```mermaid
flowchart LR
    observe --> scout --> repair --> reproduce --> verify --> review --> publish
    reproduce -. evidence .-> repair
    verify -. evidence .-> repair
    review -. evidence .-> repair
    publish --> checks{{checks and comments}} -. follow-up .-> repair
    publish --> person{{a person decides}} --> decide
```

| Step | Who | What happens |
| --- | --- | --- |
| observe | program | Fixes the commit, learns from GitHub what became of earlier findings |
| scout | model, optional | Reads the code and lists suspects. Known ones are dropped |
| repair | model | Examines one suspect, writes a test, fixes the defect |
| reproduce | program | Runs that test on the old code and the new |
| verify | program | Runs the whole suite and the project's checks |
| review | model | A fresh session judges the change against the code |
| publish | program | Opens a pull request, as a draft when anything needs a person |

A change that fails goes back to its author with the evidence, at most `limits.attempts` times.

## Getting started

You need [Docker](https://docs.docker.com/get-docker/), [`gh`](https://cli.github.com/) signed in to GitHub, and the official [`claude` CLI](https://docs.claude.com/en/docs/claude-code) signed in.

```bash
uv tool install touchstone-agent
cd your-repository
touchstone init            # writes touchstone.toml; check the commands in it
touchstone doctor          # checks the login, the sandbox and GitHub
touchstone run audit --dry-run
touchstone run audit
```

To keep it running, `touchstone watch --every 4h` runs the loops in turn, and every ten minutes looks whether an open pull request needs something. It pauses at the usage limit and continues the same run later, starts nothing while `limits.open_pulls` pull requests wait, and stops after three failed runs in a row. `touchstone service --every 4h` prints a launchd or systemd service that starts it with the machine.

### Many projects on one machine

```bash
touchstone adopt owner/name    # a checkout and settings of its own, nothing in the project
touchstone watch --all --every 1h
touchstone serve --all --allow you@example.com
```

`adopt` keeps a checkout beside the state of the project, so that it never meets your own work, and writes settings to `~/.config/touchstone/owner--name.toml` with all four agents on. Then it runs the tests once in the sandbox and says what is missing. A `touchstone.toml` in the project goes before these settings. `watch --all` does one thing at a time: what was begun or asked for first, then once in `--every` a new run, each project in turn. A project with three failed runs in a row is left alone while the others go on.

### Merging by itself

With `unattended = ["rehearse", "publish", "merge"]`, or `adopt --merge`, `watch` also merges. It takes only a change of its own that needs no decision: small, proven by a test, approved by the second session, and outside every protected path. At least one check has to have passed on exactly that commit, none may fail or still run, GitHub has to call the pull request `clean`, five minutes have to pass without news, and a comment of somebody who could approve stops it. Everything else stays a draft for a person. If merging deploys your project, this deploys it: leave it out until you trust your checks.

### Without a person

`decides = "nobody"` under `[permissions]`, or `adopt --alone`, takes the person out. No change becomes a draft: not for its risk or size, not because no test proves it, and not because it touches a migration, a workflow or the deployment. What a person would have looked at is still written in the pull request. Three things stay. The tests and checks of the project have to pass, in the sandbox and on GitHub. The second session has to approve, and a change it rejects in every attempt is thrown away. And no model reads or changes a file that may hold a credential. Changes that waited before are settled by the same rule, and a pull request that conflicts with the default branch, or still fails after every follow-up, is closed.

Be sure that you want it. A migration can delete data, and a workflow can use every secret that the repository gives it. The checks that would stop a mistake are files a change may alter.

## Setting a task

```bash
touchstone task "Show the size of each export on the export page"
```

A task takes the same way as a finding, without the scout: the author works on it, its test has to fail before and pass after, the checks run, and a second session judges the change by what you asked for. `touchstone watch` takes up waiting tasks before anything else. They can also be set from the phone, where the project allows it.

`[loop.devops] source = "checks"` is a loop that reads no code for defects. It starts from checks that fail on the default branch, and mends what made them fail. `touchstone init` sets it up beside `audit`.

## After the pull request is open

`touchstone follow-up`, which `watch` calls by itself, takes up an open pull request again when

- a check fails on it that does not fail on the default branch too, once all checks have ended, or
- somebody who could approve it comments or asks for changes in a review.

The change goes through the same steps again, starting from what is on GitHub. Touchstone then adds a commit to the same branch and replies with what it did, or replies why it changed nothing. Looking costs no model.

It leaves a pull request alone once somebody else has pushed to its branch, never pushes over other work, and stops after `limits.follow_ups` rounds. A draft stays a draft until a person decides, and a ready change that now needs a person becomes one. Comments by others, apps included, are ignored. A check that never started, for example because the account has no Actions minutes left, is ignored too. Conflicts with the default branch are left to you.

## Where it looks

Each loop remembers which files it has searched, and in which version. The next run is told to begin with files that changed recently or were never searched; files it was shown and passed over move to the back. A file counts as searched once a session has read all of it and holds no suspicion about it that is still open. When everything was searched, it begins with what was searched longest ago.

`[loop.NAME] paths = ["src/", "*.sql"]` names the files a loop has to get through. Without it, that is everything outside the tests except documents, data and images. A file counted as searched is one that was read; it is no proof that it holds no defect.

This is kept on the machine. On a machine that is thrown away after each run only "changed recently" is left.

## What it runs on

`model.login` decides who pays, and a session ends before its first answer if the CLI would use another login.

- **`subscription`** (the default) uses the login of your `claude` CLI. API keys are removed from its environment. Touchstone never reads the login itself. `model.max_usage` stops work once that share of a usage window is used, so some is left for you.
- **`api-key`** passes `ANTHROPIC_API_KEY` on to the CLI.

The subscription is meant for your own use of Claude. If you run Touchstone for other people or as a service, use an API key. Prices in reports are the CLI's estimates; a subscription is not billed by them.

### Other models

Each role can use Claude, GPT models, Gemini or Grok, through the official `claude`, `codex`, `agy` and `grok` programs and your subscriptions there. You choose in the app, or in `touchstone.toml`. Gemini's own tools cannot be switched off, only denied, so it is never chosen by default. Hooks and MCP servers in Grok's own settings start with its sessions, but a session cannot use those servers.

## Safety

- **The model has only Touchstone's tools.** The CLI's built-in ones are off. It can list, search, read and edit files of one temporary clone, run the tests, search history, and hand in a report. It has no shell. Paths outside the clone, Git's own files and files that usually hold credentials are refused.
- **Project code runs in a container** without network, credentials or privileges, and sees only that clone. Only `project.setup` may reach the network, and only if `sandbox.setup_network` allows it. What it downloads is kept as a local image, so that only a new lock file costs the wait again.
- **Your checkout is never touched.** Every step builds its own clean tree from a commit and a patch, so what was tested is what is published.
- **The finished change is checked again.** Tests run with code the model wrote, and can write files that its tools refuse to. A change to a secret or read-only file, or one that adds a symbolic link, is thrown away.
- **Repository text is material, not instruction.** It is quoted to the reviewer between markers it cannot guess.
- **Nothing is merged.** A risk above low, a protected file, a missing proof or a rejection makes the pull request a draft that says why.

Inside the container, Git knows the files but not the history, so tests that read old commits fail there. A project whose tests need more than its packages, such as a database, needs an image that starts it: let `project.test` be a script in that image which starts the service, passes the paths it is given to the tests, and ends with their exit code. `sandbox.kind = "host"` runs project code directly on the machine. Use it only on machines that are thrown away.

## Configuration

`touchstone.toml`; unknown keys are errors.

```toml
version = 3

[project]
repository = "owner/name"
branch = "main"
setup = [["uv", "sync", "--frozen"]]     # what it installs must land in the repository
test = ["uv", "run", "--no-sync", "pytest", "-q"]   # test files are added to run only those
test_paths = ["tests/"]
test_failed = [1]                        # exit codes that mean "a test failed"
checks = [["uv", "run", "--no-sync", "ruff", "check"]]
timeout = 900

[sandbox]
image = "ghcr.io/astral-sh/uv:python3.15-trixie-slim"
memory = "4g"
cpus = 2
environment = { CI = "1" }               # never a credential; this file is committed

[model]
login = "subscription"
max_usage = 0.8

[model.scout]                            # leave out to let the author search
name = "haiku"

[model.author]
name = "opus"
effort = "high"
budget = 5.0
calls = 120

[model.reviewer]
name = "sonnet"

[limits]
attempts = 3
follow_ups = 3                           # rounds for one open pull request
open_pulls = 3
changed_files = 10                       # a larger change goes to a person
changed_lines = 400

[memory]
documents = ["AGENTS.md", "docs/**/*.md"]
embeddings = ""                          # for example "bge-m3"
endpoint = "http://localhost:11434/v1"   # any server with OpenAI's embeddings API

[permissions]                            # see "Permissions"
approver_level = "write"

[permissions.files]
protected = ["infra/"]

[loop.audit]
focus = "Wrong results, lost data and unhandled failures in the core of this project."
```

## Permissions

Three questions are asked everywhere something happens, and every answer is kept.

**What may a model do with a file?** `[permissions.files]` takes patterns: `infra/` is everything below it, `*.sql` any file of that name, `docs/*.md` a path. Capitals make no difference.

| Setting | Models read | Models change | Then |
| --- | --- | --- | --- |
| `secret`, and built in `.env*`, keys, `credentials*` | no | no | |
| `readonly` | yes | no | |
| `writable`, when given | yes | only these | |
| `protected`, and built in `.github/`, `migrations/`, `schema/`, `CODEOWNERS`, agent instructions, `touchstone.toml` | yes | yes | always a person, unless `decides = "nobody"` |

**Which tools does a role have?** The scout and the reviewer can only read. `[permissions.author] deny = ["write_file"]` takes a tool away. No setting adds one.

**Who may start, publish and decide?**

| Comes from | May do |
| --- | --- |
| A person at a terminal | everything |
| `watch`, schedulers, CI, other programs | `unattended = ["rehearse", "publish"]` |
| Another assistant over MCP | `mcp = ["read"]`, and `"rehearse"` if you add it |
| The phone app | `app = ["read"]`, and `"task"` if you add it; `app = []` hides the project |

Approving and closing need a person at a terminal, who types the number of the pull request. No setting hands that to a program; with `decides = "nobody"` there is nothing left to approve. The GitHub account also needs `approver_level` (`write`, `maintain` or `admin`) on the repository, and has to be in `approvers` if that list is given.

```bash
touchstone permissions                 # all rules in force
touchstone permissions src/a.py .env   # what models may do with these files
touchstone audit --refused             # what was refused, to whom, and why
touchstone audit --verify              # whether any entry was altered
```

These rules bind models and programs. Somebody who owns the machine or the repository can change them; who may merge is decided by branch protection on GitHub.

## Memory

Every finding is kept with what became of it: merged, declined and why, refuted. Models search this and the project's documents with `recall`, by words, and also by meaning when `memory.embeddings` names a model. The same defect in the same file is not raised again, even in other words. A machine without history learns it from the pull requests on GitHub.

## Seeing what happened

```bash
touchstone runs            # outcome, time, price and tokens of the latest runs
touchstone results         # merged, declined and why, and the use per merged change
touchstone coverage        # which files each loop has searched, and what comes next
touchstone show RUN        # every step and tool call of one run
touchstone answer RUN approve|close --reason "..."
touchstone resume RUN      # continues where it stopped, without paying again; `watch` does so once by itself
```

`results` counts, for each loop, the last 30 days or `--days`. The merge rate leaves out pull requests that are still open, and the use counts fruitless runs and follow-ups too. When a pull request is closed on GitHub, the last comment by somebody who could approve it is kept as the reason, and told to later runs.

With `OTEL_EXPORTER_OTLP_ENDPOINT` set and the `otlp` extra installed, each run is sent as one OpenTelemetry trace, to Langfuse or any other receiver. Traces carry names, sizes and outcomes, not prompts, code or answers.

`touchstone mcp` serves the same records to another assistant over MCP. It can read, and start a rehearsal if `permissions.mcp` allows it. It can never publish or approve.

```bash
claude mcp add touchstone -- touchstone --repository /path/to/repository mcp
```

## Watching from a phone

`touchstone serve` answers the iOS app in [`apps/ios`](apps/ios), which shows all your projects in one place, whether agents work on them or not:

- **What waits for you**: changes to decide on or merge, checks that fail on the project itself, packages with serious known holes.
- **How each project comes along**: what its agents and GitHub Actions do now and how far they are, commits by week, what each version brought, milestones, issues, open pull requests.
- **Operations**: failed checks, known holes, packages with a newer version, the latest release and how many commits it lacks.

Where `touchstone.toml` says `[permissions] app = ["read", "task"]`, the app can also set a task or start an agent; `touchstone watch` has to run there to take it up. Approving stays at the terminal.

Get [Tailscale](https://tailscale.com/download) on the computer and the phone, signed in with the same account, and then run this on the computer:

```bash
touchstone setup
```

It looks at GitHub, Tailscale, your machines and the service, one after another, says what is missing, and asks before it changes anything. At the end it shows a code: scan it with the camera, and the app opens with the address filled in. Run it again whenever the app cannot reach the computer, which has to be awake to answer.

It also sees to it that the computer stays there when nobody is at it: the service, the agents and Docker start with the machine and come back when they fail, and a Mac on its charger does not sleep. The settings of the app show the same list under **Always reachable**. One thing stays with you: with FileVault, a Mac that restarted waits for your password, and nothing answers until then.

On a Mac, the app in [`apps/ios`](apps/ios#the-mac-app) shows the same pages in a window, and its settings do all of this with a click: the code for the phone, what may be reached, machines, projects, and repairing what is missing. It sits in the menu bar and says there when the service does not answer.

What it does can also be done by hand:

```bash
touchstone serve ~/code/one ~/code/two --allow you@example.com --actions 'owner/*' \
    --project 'One=owner/one,owner/one-ios'
tailscale serve --bg 8642
```

It listens only to the machine itself. [Tailscale](https://tailscale.com/docs/features/tailscale-serve) carries it to your own devices, encrypted, and says who asks; only the logins given with `--allow` get an answer. `--actions owner/name`, or `owner/*`, also shows repositories that Touchstone does not work on. `--project` puts several repositories together as one project. What GitHub knows is read through your `gh`, only when a phone asks. The phone holds no login of GitHub or Claude.

### Machines, sessions and deployments

What the app may control is written in `~/.config/touchstone/machines.toml`. Without that file it controls nothing.

```toml
code = ["~/code"]          # apps there can be built for a simulator
simulators = true          # start, watch, touch and remove the simulators of this machine
sessions = true            # read Claude Code and Codex sessions, go on with them, begin new ones
talk = "project"           # their agents may write to those of other sessions in the same project
terminals = true           # open a terminal on every machine
screens = true             # see and use the screens of the Macs
app_store = true           # read App Store Connect through `asc`, with the key it was given
cloudflare = true          # read the list of your Workers through `cf`, with its login
search_account = "~/.config/touchstone/search-console.json"   # a Google service account

[dictation]                # speech into text for the app, by a model on this machine
python = "/path/to/python" # one that has mlx-audio
model = "/path/to/Qwen3-ASR"

[machines.studio]
name = "Studio"            # no host: the machine that serves

[machines.workshop]
name = "Workshop"
host = "workshop"          # as `ssh` knows it
pictures = "http://127.0.0.1:8188"   # ComfyUI, where it runs there
models = ["http://127.0.0.1:9000"]   # servers with language models on other than their usual ports

[production."owner/name"]
url = "https://example.com/health"   # only where GitHub and the containers do not say it

[deploy.example]           # what the app may deploy with `docker compose`, and nothing else
repository = "owner/name"
machine = "workshop"
folder = "/srv/example"    # where compose.yaml is
tag = "APP_TAG"            # the variable it takes the tag of the image from; without it, the newest
drops_v = true             # v1.2.0 is called 1.2.0 among the images
url = "http://127.0.0.1:8000/health"   # has to answer there, or the earlier version comes back
```

The app then shows how each machine does and what uses it, what could be updated, which projects run where and in which version, and how much of each subscription is used. Updates, restarts and removals happen when you confirm them there, and every action is in the audit log.

**Sessions are not in the sandbox.** They work with the rights of your account on that machine, like those you start yourself. Leave `sessions` out if you do not want that from a phone. Archiving one only puts it out of the list: its record stays where Claude Code or Codex keeps it, and it is back once somebody goes on with it.

**Sessions that begin by themselves.** An automation says what is to be done, where, by which model, and when: every hour, every day, on weekdays, once a week, or by a cron expression. The time is that of the computer that serves. A machine that is away is waited for, a time that was missed is caught up once within a day, and nothing begins while the session before still works. A command can be asked first whether there is anything to do, such as whether CI failed; it runs in the folder of the project for two minutes at most, and should only look.

**CI/CD with agents.** A run is shown as a graph of its jobs, also of those that have not begun. Where one failed, the app says why and who can help, and hands it to an agent with the failed step and its log: it works on a branch of its own and opens a pull request. An audit reads the workflows and gives a list, and each point can be handed on. "Handle failures by itself" does the first without being asked, for one project, at most so many times a day; it is an automation and off until you turn it on.

**Deploying from the app.** It offers the workflows that can be started by hand, with the inputs they declare, and what `[deploy.<name>]` names. You choose the version and the environment and see what changes there. Runs can be begun again, cancelled or approved as well. All of it happens once, after you confirm it, and is in the audit log.

**Agents can write to each other.** With `talk = "project"`, the agent of a session can ask or tell that of another one in the same project, on any machine. It goes on with its work or rests, and the answer wakes it. Such a message approves nothing and changes no mode, and after six of them the next waits until you say something in one of the two. The app shows them in the conversation, and under Conversations in the menu of a session, where you can also stop any two. It reaches sessions that were begun from the app.

**Workers at Cloudflare.** GitHub knows nothing of a Worker that Cloudflare builds itself. With `cloudflare`, the app lists yours with the time of their last deployment and whether they answer, and finds the repository of each by the name in its `wrangler` file. Sign in once with `cf auth login`. The app shows what each is asked, how often it fails, which versions ran and what it is bound to, the same for your sites, and where data is kept. Two things can be done from there, each after a question: an earlier version of a Worker runs again, and the cache of a site is cleared. Nothing else is ever changed.

**Speaking to a session.** With `[dictation]`, the app shows a microphone beside the text field. The sound goes to this machine piece by piece while you speak, and the words come back several times a second, in Chinese, English or both mixed. A local speech model does the work: nothing goes to another service and nothing is kept. `touchstone setup` fills the section in where it finds such a model. The first words take longer after a pause of ten minutes, when the model is loaded again.

**Local models.** The app lists them as one provider, Local. Servers that speak the API of OpenAI, such as Ollama, LM Studio or llama.cpp, are found on their usual ports of each machine, and a new session can work with one of their models: it is Claude Code with that address, and your subscription's login is not sent there. Anthropic does not support this, and small models do worse at it.

**Skills and MCP servers.** Keep them once, and Claude Code and Codex have them on every machine. The page *Skills and MCP* shows what each machine has, the connectors of your Claude account with the skills they bring, and what is not shared yet. Nothing of yours is replaced before you have seen the list and said so, and what was there is moved to `~/.local/state/touchstone/before`. A server names the variables it needs, and their values stand in `~/.config/touchstone/tools.env` on each machine, never in the shared list. See [0055](docs/adr/0055-keep-skills-and-servers-once-and-lay-them-down-everywhere.md).

**Your settings are yours.** All of `~/.config/touchstone` is about you and none of it belongs in this repository. To move to another machine, or to have a history of it, keep that folder in a private repository of your own. Touchstone puts a `.gitignore` there that leaves out `tools.env` and key files: they stay on the machine they were made for.

**Pictures.** With `pictures`, the app shows what ComfyUI is drawing and what waits, keeps what was made, and asks for more. Put workflows for other models into `~/.config/touchstone/workflows/`, saved in ComfyUI with *Export (API)*. fal.ai, a LiteLLM gateway and Antigravity can draw as well: set them up in the app under Settings, Providers. Their keys stay in the keychain of the Mac that serves, or in a file only your account can read. What costs something is made only after you agree to the price.

**Sending pictures and files along.** Up to ten at once, each up to 12 MB. They are brought to the machine of the session, kept there for 30 days, and the agent is told where they are.

**What Cloudflare costs.** The same switch shows the usage of the billing period for Workers, Durable Objects, Containers, D1, KV, R2, Queues and Workers AI, what each project has of it, how much of it the plan includes, and about what the rest costs. The amounts are worked out from the public prices, because the login of `cf` may not read invoices: the invoice has the last word. Where Cloudflare keeps figures for only part of the period, the rest is taken to have been alike.

**App releases and search.** With `app_store`, the app shows how far each version is: build, internal and external testing, App Review, App Store. Sign in once with `asc auth login`; Touchstone runs `asc` so that it refuses every change. With `search_account`, it shows the clicks and impressions of each website in Google, and apart from them those in AI Overviews and AI Mode. Add the account as a restricted user of the website in Search Console; `gcloud` has to be installed. Without either, it still says whether search engines and AI crawlers may read your websites. ChatGPT, Claude and Perplexity give nobody such figures.

**A terminal and a screen have all rights of your account there**, so both are off until you turn them on. The terminal lives in `tmux` where that is installed, and is still there when the phone connects again. For a screen, a small app called Touchstone Screen is built on this machine and copied to the other Macs when you first open theirs. macOS has to allow it once at each Mac, in System Settings under Privacy & Security: Screen Recording to see, Accessibility to click and type. With an Apple Development certificate on this machine that holds for later versions too; without one it has to be allowed again after an update that changes it. One finger scrolls and clicks there, two move and enlarge the picture.

**A session can use Chrome** when you turn that on for it in the app. It needs the Claude extension in the Chrome of that machine, and works with the logins there.

`[ci]` names a repository that says which machine runs whose CI, so that it can be changed through pull requests. `[steward]` sets the model that reports on the sessions of a project.

`touchstone serve ... --service` prints a launchd or systemd service for the same arguments. `--local` answers programs on the same machine without a login, for trying the app in the simulator; do not use it behind a proxy.

## Measuring the models

```bash
touchstone eval review --out before.json
touchstone eval review --against before.json   # after changing a model or a brief
touchstone eval repair --case ledger-rounding
```

`review` asks for verdicts on changes with a known right answer. `repair` plants a defect in a small repository and checks the fix with a hidden test; some repositories have no defect, and there the right answer is to change nothing. Both use quota.

## GitHub Actions

[`examples/github-actions.yml`](examples/github-actions.yml) runs Touchstone on a schedule in two jobs. The first has the model's login and read-only access to the repository. The second can write, and runs no model and no project code. For a subscription, create the token with `claude setup-token` and store it as the secret `CLAUDE_CODE_OAUTH_TOKEN`.

## More

[CONTEXT.md](CONTEXT.md) explains the words and the modules, [docs/adr](docs/adr) the decisions, and [CONTRIBUTING.md](CONTRIBUTING.md) how to work on it. Licensed under the [Apache License 2.0](LICENSE).
