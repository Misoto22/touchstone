# A Machine That Comes Back by Itself

A Mac restarted after a kernel panic, and the phone reached nothing for over an hour. The service came back only when its owner signed in, the virtual machine that Docker runs in did not come back at all, and the agents had been started by hand. Nothing had said so before.

**What has to be so is written down once**, in `touchstone.lasting`: the service and the agents start with the machine, Docker too, Tailscale is connected, a Mac on its charger stays awake, and nobody is needed after a restart. `touchstone setup` puts each of them right after asking, and the app shows the same list in its settings. Running setup again also writes an older service anew, for the same arguments.

**The system starts a service again whenever it fails**, not only when a signal ended it. `watch` still stops for good after three failed runs in a row, and ends without an error for that, since starting it again would only go on failing and use quota.

**`watch` waits for Docker** for up to five minutes when it begins. After a restart both begin at the same moment, and the first run would otherwise fail for no reason of its own.

**Homebrew starts Colima**, with `brew services`, which already knows how. Another Docker than that is its owner's to set up.

**FileVault stays on.** It keeps a Mac locked after a restart until somebody types the password there, and nothing of ours runs before that. Turning it off, or signing in automatically, would leave the disk open to whoever holds the Mac. So setup and the app only say it.
