# Agents Write to Each Other

Two sessions often work on one project, and what one of them knows the other one needs. Until now their owner carried it: read in one, typed into the other.

**Mail, and nobody waits.** An agent has four tools: `sessions`, `ask`, `tell` and `reply`. An agent that asks ends its turn and is woken by the answer. The service delivers a message by saying it to the other session, which also begins one that is closed.

- A call that waits for the answer was the other choice. It keeps a session busy for as long as the other one works, and two that ask each other wait forever.
- A shared board that agents look at was the third. Somebody has to remember to look.
- One agent that starts and commands others is a different thing. Here no session can start, stop or answer for another.

**A file, not an address.** `talk.py` is a small MCP server beside the session. It lays a message down in the folder of the sessions, and the service takes it over the shell it has to that machine, with one call that waits. So no machine needs a port, a token or a way to the service. Nothing waits where the switch is off or no session is at work.

**Who writes is not up to the agent.** Each session gets a random key when it begins, and the service knows whose it is. That keeps an agent from posing as another one in words. It is no wall between programs of one account: who has a shell there can read the key of a session beside it, as it can read the session itself.

**It is never a word of the owner.** The service frames and escapes the message, and says in it that another agent wrote it, that it approves nothing and changes no rule. The receiver keeps its own mode, model and effort: one that only plans goes on planning. Words of the owner that wait go first. In the record mail is a kind of its own, so that no title, steward or session that takes over reads it as an order.

**Claude Code asks about these tools in plan mode, even where they are allowed.** `host.py` says yes to them, and only to them, because the owner did so with the switch.

**Off until it is turned on, and then within one project.** `talk = "project"` in `machines.toml`. Mail can carry what one session has read into another, and a project is as far as that should go without being asked.

**It ends by itself.** After six messages without a word of the owner in either session the next one waits for that. A session writes ten in an hour at most, and two sessions twenty in a day. The same words are not sent twice within ten minutes, a message has 4,000 characters at most, and one that waited for a day is void. The owner can stop any two. Each message is in the audit log, without its words.

What this does not do: whoever asked is not told when the other one never answers, and only sessions that were begun from the app can be written to.
