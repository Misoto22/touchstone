# Report on Sessions With Stewards, and Check Rules With Hooks

Many sessions on several machines left their owner with two questions: what is going on in this project, and do they all keep to the same rules.

**A steward reads, and has no tool.** Each project can have one. It is given the ends of the project's sessions and answers with a form: a report, and orders for sessions it was told about. Our code carries an order out after the owner tapped it, or at once when the owner has just asked for it in their own words and `acts` allows that. What a session said may come from anywhere, so a report alone never starts anything.

**There is one set of conventions, and a project may differ.** They say where checkouts and worktrees lie, and how branches, commits and pull requests are written. Sessions begun from the app get their folder and branch from there. What lies elsewhere already is shown as different and never moved, for work may be going on in it.

**What matters is checked and not only asked for.** A prompt can be forgotten. For Claude the same rules run as hooks before and after each tool: names of branches and commits, protected files, the form of keys in what is written, and a last check before it ends. They stop slips. They do not stop somebody who wants to get around them, which is the work of a sandbox.

**Codex gets the rules only as a prompt.** It skips hooks that its user has not trusted, without saying so, and trusting them is a step that only its user should take. The app shows what differs from the rules afterwards, whoever wrote it.

## Exception to HAR-NAME-006

- Rule: branches are named `<type>(<scope>)/<short-kebab-topic>`.
- Scope: branches that Touchstone's own agents push, which are named `touchstone/<finding id>`.
- Reason: runs find their own pull requests again by this name, also on a machine without history.
- Owner and approval: Henry Chen, pending.
- Review: 2027-04-01.
