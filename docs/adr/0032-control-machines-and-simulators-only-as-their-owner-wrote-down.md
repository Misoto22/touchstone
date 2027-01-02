# Control Machines and Simulators Only as Their Owner Wrote Down

The owner wanted the app to run everything their work runs on: several machines, the simulators on one of them, builds, updates and CI, from a phone and with as few limits as possible.

**`machines.toml` is the permission.** It names the machines, the folders with code, and whether simulators and sessions may be used. It is a file on the machine that serves, and the app cannot write it. Without it nothing can be controlled. Within it there is no further question, apart from the confirmation in the app where something is removed, restarted or updated. Every such action goes to the audit log with who asked.

**Other machines are reached through `ssh`, and nothing is installed there.** The scripts that look at a machine are sent to its shell or its `python3` as they are. An agent of ours on each machine would have answered faster, but it would have been one more thing to keep up to date and to guard. What a machine is worth knowing for is only asked while somebody looks.

**The phone talks to one machine, and that one to the others.** Tailscale carries both. The service listens to its own machine only, and `tailscale serve` adds the encryption and says who asks. No port is open to the internet, and the phone holds no key to any machine.

**A simulator is touched by a test that never ends.** The app streams pictures of it, and taps go to a small UI test that we build and start inside it. It answers on this machine only, and only to who knows its key. Sending events to the window of the Simulator was the other way. That needs macOS permissions for screen and mouse, and takes the mouse from whoever sits there. The test uses private functions of XCTest, so a new Xcode may break touching, and never looking.

**Long work is a job in memory.** What the app knows of a build or an update is lost when the service restarts, and it has to be tapped again. What was said to a session is different, since it cannot simply be tapped again: it waits in SQLite, and is handed over at most once. A message broker was considered. There is one process that sends and one owner who asks, so a broker would add a server to run and no guarantee that a table does not give.

**CI stays in the owner's repository.** Which machine runs whose jobs was already written in one repository. A change from the app is a pull request there, checked and applied by the commands that `machines.toml` names. Changing GitHub and the runners directly would have been quicker, and the repository would have stopped being true.

**What can go wrong.** Whoever holds the unlocked phone can restart a machine or remove a simulator. That is what was asked for. Take the login out of `--allow`, or remove the phone from the tailnet, and it can do nothing.
