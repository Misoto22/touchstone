# Show Progress by Reading, and Never by Asking the Run

The phone app shows what every project is doing. A run knows nothing about it.

**A run writes down where it is before it works.** Each step is noted when it begins and each tool when it is taken up, in the same journal as everything else. `touchstone serve` is another process that reads it. If it stops, or was never started, runs go on unchanged. A run whose process is gone is shown as interrupted.

**Steps, not percent.** A change can be sent back to its author, and then the later steps lie ahead again. A percentage would run backwards. GitHub Actions shows how many steps are done of those known so far, and jobs that wait for others add theirs later.

**GitHub is asked only while somebody looks.** The operator's `gh` and its allowance of requests are shared with the operator. Answers are kept for seconds and asked for again with their tag, which GitHub does not count when nothing changed.

**The service listens to its own machine, and Tailscale says who asks.** A password of our own would have to be made, stored and carried to the phone. `tailscale serve` already encrypts, and names the account in a header it removes from incoming requests. A request without that name is refused, which covers Tailscale's public Funnel and other proxies. Names of hosts are checked, so that a web page cannot lead a browser there.

**Approving is for a person at a terminal.** A phone can be lost. What the app may set is in [0030](0030-set-tasks-from-the-phone-but-decide-at-the-terminal.md).
