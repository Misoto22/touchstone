# Show the Way of a Change, and Let Agents Mend It

GitHub shows a run as a graph, but only once its jobs exist, and it says nothing of where the change goes afterwards. Four boxes called CI, CD, staging and production said too little of both, and a project that Vercel or its owner deploys looked as if it had no delivery.

**The plan of a run comes from its file at its commit.** `ci_plan` reads `needs`, matrices and reusable workflows there, so a job has its place before it begins and nothing jumps in later. How long it takes is the median of the last runs that passed. The core makes the graph from it: columns, rows, and the jobs that decide how long it all takes. The app only draws. What moves for minutes, such as a job that fills up, is told once to Core Animation: as SwiftUI animations, sixty jobs kept the main thread busy for most of the time.

**What a workflow does is in its steps, not in its name.** `ci_files` says whether one delivers, where to and with which inputs. The name is the last hint, for a file that cannot be read. A host that takes each push, and an owner who deploys by hand, are deliveries too.

**A chain has links, and each has one state and one reason.** Code, CI, machine, build, delivery, production and address. The core makes it from what the feeds say already, and nothing is asked twice. The first link that is broken stands out, and what lies behind it is pale: a red address after a red build says nothing new. What was not read yet says that, and is never called missing.

**A failure has someone who can help.** `ci_faults` reads it from the log and the notes of GitHub: run it again, an agent, or only the owner, who has to pay, sign in or allow something. No agent is begun for what no agent can do.

**An agent for the CI is a session like any other.** It has its own worktree and branch, the model that its owner chose, and ends in a pull request that the owner merges. The log is fenced and called what it is, for a stranger may have written it. An audit only reads, and ends in a list whose points can be handed on one by one.

**Handling failures by itself is an automation with another trigger.** A second machinery would have needed its own limits, its own list and its own switch. One failure is taken once, a workflow twice at most until it passes again, and so many a day as its owner says. It waits while little is left of the subscription. It is off until it is turned on for a project.

**Only the owner deploys.** Deploying, running again, cancelling and saying yes each happen once, after a tap and a question, and are in the audit log. What GitHub refused is told and not tried again. A workflow is offered only where its file has `workflow_dispatch`, with the inputs that it declares, and nothing else is passed on.

**Docker goes only where `machines.toml` says.** `[deploy.<name>]` names the machine, the folder, the compose file, the services and the variable that takes the tag. The app names one of these and a tag. It pulls, starts, waits until the services are healthy and the address answers, and brings the earlier image back where they are not. Where the pull fails nothing was touched. A free command from a phone was never an option: see [0032](0032-control-machines-and-simulators-only-as-their-owner-wrote-down.md).

What this does not do:

- It starts no deployment at Vercel or Cloudflare themselves, because their logins here only read.
- The tag that compose was given is not written into the folder. Whoever runs `docker compose up` there by hand has to name it again, or gets what the file says.
- Only the latest commits of a project are known, so the distance of an environment that is further behind is not told.
