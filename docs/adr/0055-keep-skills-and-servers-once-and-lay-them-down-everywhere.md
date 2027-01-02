# Keep Skills and MCP Servers Once, and Lay Them Down Everywhere

A skill lay in a folder for Claude Code and in another for Codex, on each machine again, and nobody knew which copy was the newest. MCP servers were written down by hand in two formats. A first design only switched what each program had. It changed no file, and so it also moved nothing to a new machine.

**The owner's settings hold the one original.** `~/.config/touchstone` on the machine of the service has `kit.json` with the servers and switches, and `skills/` with a folder for each skill. `conventions.json`, the names of branches, commits and pull requests, lies there as well. The folder holds no state, so its owner can keep it in a private repository of their own. A `.gitignore` names what may go in, and leaves out the rest, since a key may lie beside it under any name. This repository stays free of anybody's settings.

**A machine is brought to it, and remembers what was laid.** `there_lay` keeps the skills in `~/.local/share/touchstone/skills` and links them from where each program looks. `laid.json` names what is ours. Only that is changed or taken away later. A machine that was away, or is new, catches up when it is next seen. Empty settings take nothing away by themselves, because a service whose settings were lost looks just like that.

**What the owner had is never written over.** A folder that is the same gives way to a link. One that differs stays and is shown, until its owner says so for that machine. It is then moved to `~/.local/state/touchstone/before`, as are the settings of both programs before their first change. Something that was written into our copy on a machine counts as the owner's too.

**Skills that something else keeps up to date are left alone.** An app that links its own skill would put it back at each update, and then there would be two owners.

**The programs write their own settings.** Servers go in and out with `claude mcp` and `codex mcp`. There is one exception: `codex mcp add` with an address begins to sign in at once and opens a browser on that machine. So that table is appended, read back by Codex, and undone if Codex cannot read it.

**A key never leaves its machine.** A server names a variable. `with-keys` reads the value from `tools.env` there and gives it to the one program that needs it, or to Claude Code as a header through `headersHelper`. Codex takes a token only from its environment, so such a server is given to sessions that begin in Touchstone and is not written down for others.

**Connectors are read from Claude Code and never copied.** It starts for a few seconds, says which servers the account has, how they stand, which picture and how many tools they have, and is ended before any model is asked. Their login stays with the account. For Codex the address is put on the shared list, and the owner signs in there. In Claude Code the connector and that entry are one line, and the entry is not laid down a second time.

**Skills that a server brings along stay with the server.** What sessions were told of them is read from their records, and a server without a login is asked itself. They are shown with the picture of their server and are not copied, since the server would be the newer one from the next day on.

What this does not do:

- ChatGPT and Claude on the web and on phones do not read these files. They have connectors and plugins of their own.
- Two services that lay down different things on one machine would undo each other's work.
- A skill that was changed on a machine is not merged. Its owner chooses one of the two.
