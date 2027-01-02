# Set Tasks From the Phone, but Decide at the Terminal

The app first showed what agents did, and how many of their changes were merged. Its owner wanted something else: one place that says how all projects stand, what waits for a person, and where work can be asked for.

**A project is a name over repositories.** An app and its server are one thing to their owner. Runs, permissions and journals stay with a repository, and only the service groups them, by `--project`. Projects without agents are shown like the others.

**A task is a run like any other.** It skips the scout and the limit of open pull requests, for a person asked. It skips nothing else: the test that fails before and passes after, the checks, the review, the policy. So a task from a lost phone can at worst open a pull request.

**The project allows it, not the service.** `app = ["read", "task"]` is in `touchstone.toml`, which is reviewed like code, and reading alone is the default. The service only puts the task in the journal. `touchstone watch` takes it up, so nothing starts in the process that listens.

**A loop has a source.** DevOps starts from checks that fail on the default branch, where audit, security and docs start from the code. Everything after that is shared. Loops for more tests or for speed were left out: a test that fails before and passes after cannot prove either.

**Development is read from GitHub, and nothing of it is kept.** One GraphQL request for each repository brings release, commits, pull requests, milestones, issues and alerts. Package updates are the pull requests of Dependabot or Renovate, so the app shows only what an updater has found. Reading lock files ourselves would be a second opinion to keep up with each ecosystem.

**A pull request that fails is no failure of the project.** Only runs of the default branch, and of versions made from it, count among what waits for a person. Counting all of them, a third of the real list was noise. For the same reason several alerts about one package are one line.

**Each project is on the first page once.** The app first had a list for every question, and a project could stand in four of them. Now it stands where it needs its owner, where it is at work, or with the rest. Its page has three parts: overview, agents, DevOps. A list shows its first rows and the others when asked. Colour says only how something stands.

**What is not known is not called good.** A repository where GitHub does not look for known holes says that alerts are off, never that it has none. Commits are counted by GitHub week by week; the last hundred merges, which the app counted first, cover only days of a busy project.

The same holds for an answer that is missing or old. Each part of a project says when GitHub did not answer, and the first page, the widget and the DevOps lists say "quiet" only when everything was read. Whoever looks after a long pause waits for the newer answer, since a background look asks only once.

**The phone notifies itself.** iOS wakes the app now and then, and it compares what it reads with what it has told. A push service would need a server of ours and a way out of the tailnet, for news that can wait an hour. Each fact is told once for as long as it lasts, and one is not forgotten merely because GitHub did not answer. The last answer is kept in files of the phone that are left out of backups, and it goes when the owner disconnects.
