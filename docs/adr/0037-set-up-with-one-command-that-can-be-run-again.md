# Set Up With One Command That Can Be Run Again

Somebody new had to read four parts of the README before the phone showed anything: sign in to GitHub and Tailscale, write `machines.toml`, keep `touchstone serve` running, and share it. Each of them fails in its own way, and mostly silently.

**`touchstone setup` goes through them in order and is never finished.** Each step first looks at how things are. What is there stays as it is, so the same command sets up a new machine and finds out why an old one no longer answers. It does not keep a list of what it has done, because that would be wrong the first time somebody changed something by hand.

**It asks before it changes the machine**, in the words of the command that it runs. Without a terminal it changes nothing and only says what is missing. Signing in, installing programs and turning on certificates stay with the owner, since those need an account or a password.

**Nothing but Tailscale is used to reach the computer.** The service listens only to the machine itself, `tailscale serve` passes requests on and says who asks, and only the login that set it up is answered. A relay of our own would have been simpler for somebody without Tailscale, and would have carried everything the app shows through a server of ours. Where something else is shared already, another port is used beside it.

**The phone gets the address from a code.** The camera of the system reads it, so the app needs no permission for that. Anybody can make such a code, so the app only fills in the address, and its owner connects. The code holds no secret: without the login it is of no use.

**`segno` draws the code.** It is written in Python alone and needs nothing else. Drawing a code ourselves would have been more to maintain than the rest of the command.

**Where a machine stands is asked of nobody outside.** Tailscale knows which of its relays is nearest and where that is. The app shows that city, and says that it is near it. A service that looks up addresses would be more exact, and would learn every address of the owner.
