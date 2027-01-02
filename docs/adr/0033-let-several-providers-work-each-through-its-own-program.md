# Let Several Providers Work, Each Through Its Own Program

The owner pays for more than one subscription, and wants to choose who does what, see what is left of each, and move on when one is used up.

**Each model comes through the official program of its maker.** `claude`, `codex`, `agy` and `grok` are started like the first one was, with our tools and nothing else. We never read a login. The programs are asked whether somebody is signed in and how much is used. Signing in happens on the page of the provider, and the program keeps what comes of it.

**They are not guarded equally well.** Claude, Codex and Grok run with their own tools switched off. Grok keeps the two that find and call the tools of a server, and runs with a home directory of its own, so that it finds its login but not the settings of other programs. What the owner set in Grok itself still loads, hooks included. The tools of `agy` cannot be switched off. We deny those that reach the machine, and end a session that turns to any other, which is after it tried. So Gemini is never a default, and a project that must not take that chance does not name it.

**A program that does not say how much is used gets no work.** The limit is the owner's, and nobody could tell whether it is reached. Claude says it while it works, the others are asked before.

**A used-up allowance moves work to another provider, never to another account of the same one.** The owner can name a spare for that. Several Claude accounts can be kept, each in a configuration directory of its own, and the owner picks the one that works from the next session on. Going from account to account by itself would be a way around the limits of a provider.

**A session can go on with somebody else.** Providers cannot read each other's sessions. Where the owner picks another one in the middle of a talk, a new session starts in the same folder and is given the end of the old one. It says so, since it does not know all that was said.

**Sessions begun from the app are not in our sandbox.** They are ordinary Claude Code and Codex sessions on that machine, with the rights of the account there. That is what makes them useful, and it is why `sessions` is a switch of its own in `machines.toml`, which is off by default. What holds for the unattended agents, such as containers and no credentials, does not hold for them.

**Use is counted from the records the programs keep.** Each machine reads its own and sends only numbers. What they would cost at the API comes from a price list in this repository, and is always called an estimate, as a subscription is not billed by it.
