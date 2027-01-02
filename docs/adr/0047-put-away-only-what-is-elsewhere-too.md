# Put Away Only What Is Elsewhere Too

A session that works apart leaves a worktree behind, often with gigabytes of packages in it. After some weeks there are dozens, and nobody remembers which of them still holds something. And while a session works, a question about it either waits or changes what the session is about.

**The machine looks, and the machine decides.** `there.py` lists all worktrees with what is in each that is nowhere else: files that are not committed, and commits that are neither with the remote nor in the main branch. When one is to be put away it looks again at that moment, and then asks `git worktree remove` without `--force`, which looks once more. What has work in it, a session or another program that is open, or is the main checkout, stays, and the app says why. There is no button that overrides this.

**Merged means that the content went in.** GitHub puts a branch into one new commit, and git then calls the branch unmerged for ever. So each file that the branch changed is looked for in the history of the main branch, as it was at the end of the branch. Where others changed the same file in between this finds nothing, and the branch is kept. What was merged is known as of the last fetch: looking at a list asks no remote. The commit of a branch that was removed is in the log of what was done.

**The size is the room that comes free.** Package managers give one file many names, and it takes its room until the last of them is gone. Only what a worktree has for itself is counted. This takes long, so the list comes first, and sizes are kept for six hours.

**`.worktreeinclude` names what comes along.** It is the file that other tools read too. What it names and git ignores is copied into a new worktree, never over something, never through a link.

**A question on the side goes to a copy.** Claude Code copies a session itself. The copy only plans, is in no list, and becomes a session like any other when its owner keeps it. Another model is asked in a copy that ends before the last question, so that it does not see the answer that is there. A provider that cannot copy is told what was said last, as when it takes a session over.
