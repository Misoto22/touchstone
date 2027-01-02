# A Session Stays Open and Can Ask

Every message to a session started `claude --print` anew. A start takes half a second and more with plugins, nothing could be said while it worked, and whatever needed a yes was refused without anybody being asked. Other apps for coding agents let their owner approve from a phone, talk in between, and comment on the lines of a change.

What was missing beside them, in the order in which it is taken up:

1. An answer to permissions, questions and plans, and words while it works.
2. What a session changed, line by line, with notes that go back to it.
3. Finding a session by what was said in it.
4. The pull request of a session: its checks, and repairing them.
5. Any prompt on a schedule.
6. Worktrees with their sizes, and putting them away.

The first three are built with this decision.

**A small program stays with each session of Claude Code.** `host.py` keeps the official `claude` open with `--input-format stream-json` and `--permission-prompt-tool stdio`, the same way the Agent SDK does. It lies on each machine like `there.py` and needs nothing but Python. The subscription, the settings and the record of the session stay those of Claude Code.

- The Agent SDK itself was the other choice. It needs Node or a Python package on every machine, for the same program and the same lines.
- A terminal that is read from the outside was the third. What it shows is made for eyes and changes with every release.

**It is open for as long as that is of use.** After fifteen minutes without a word it ends, and no more than three wait beside a new one. The next message starts it again from the record. It also starts again when another effort is asked for, and when somebody went on in a terminal meanwhile, because it would not know of that.

**A yes holds for one thing, or for this session.** Nothing that is allowed from the app is written into the settings of a repository or an account. A plan that is agreed to may edit files, as in Claude Code itself.

**Git only reads when changes are shown.** No helper that a repository names is run, and a file that often holds secrets is named without its lines.

**Codex stays as it was.** Its `exec` cannot ask. Its app server can, and is the way there when it is needed.
