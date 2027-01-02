# Show Where Things Run From What Really Runs

The owner asked where each project runs, in which version and since when, and what each machine is busy with.

**What is seen counts more than what was reported.** GitHub keeps deployments, and the machines know their containers. Where both tell of the same place they become one entry, with the commit, the machine and the time of the container. In the first real look, one server still ran an older commit than the newest deployment on GitHub named. A failed deployment stays visible beside the version that goes on running.

**A container belongs to a project by its labels.** `org.opencontainers.image.source` and `revision` are written by the usual build actions. Guessing from names was left out. For a place that neither source knows, or whose health is asked at another address, the owner writes `[production]` in `machines.toml`.

**Health is asked as a visitor would.** An answer that asks for a login shows that the service is up. One that leads to the login of somebody in front of it, such as an access proxy, shows nothing about the service, so it is not checked.

**Use of a machine is told by what started it.** Processes are put together under the session, the CI job or the container they belong to. Pictures and films come from the queue and the history of ComfyUI. Who asked for one is known only if the program that asked wrote `touchstone: {project, session}` into `extra_data`. Otherwise the app leaves it open instead of guessing.

**Upgrades are merged on checks, with no model.** Dependabot proposes, the project's checks judge, and one is merged before the next begins. It is off unless `[upgrades] automatic` says otherwise. An ordinary one waits some days, in which a bad release is usually noticed, and one that closes a known hole does not.

**Marks of languages and packages come from Simple Icons and SVG Logos**, both CC0, and those of the makers of AI models from LobeHub Icons, which is MIT; its licence is in the app. The marks themselves remain trademarks of their owners, and are used only to name them.

**Workers are read from Cloudflare with `cf`, which keeps the login.** Workers Builds deploys from a branch and tells GitHub nothing, so a project could run there and not be seen. One list has the name of every Worker, its domains and the time of its last deployment. The `wrangler` file of a repository says which are its own. The list has no commit, so none is shown, instead of guessing one from the branch.

**Costs at Cloudflare are an estimate, and are called one.** The login of `cf` is not allowed to read invoices, and a token that may would be one more secret to keep. Usage and public prices are enough to see what grows and what it will roughly cost.
