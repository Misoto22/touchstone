# Let the Official CLI Run the Model and Own Everything Around It

Touchstone was rewritten around this decision. It supersedes records 0001 to 0024, which describe the earlier design and stay for history.

**The model loop belongs to the `claude` CLI.** Touchstone has to run on a personal Claude subscription, and a subscription login may only be used by Anthropic's own programs. So Touchstone does not call the Messages API and never reads the login. The price is less control over the conversation itself, and one supported provider.

**The tools belong to Touchstone.** The CLI's built-in tools are switched off and replaced by an MCP server of ours. An earlier draft restricted the built-in tools with permission rules; that leaves the limits in another program's hands. With our own tools, paths, secrets, call budgets, tests in a sandbox and the form of a report are all checked in one place, and every call is recorded. The first event of a session lists its tools and its login, and the session ends there if either is not as agreed.

**Programs decide, models propose.** Proof is a test run on two clean trees. A model's word that something was tested is never evidence.

**The order of steps is a LangGraph graph.** Runs wait for people for days, retry with evidence and survive crashes. Checkpoints, interrupts and conditional edges are what the library is for. Each model step is a fresh session, so the state between steps is small, readable and validated.

**Project code runs in one container per command.** It starts in a fraction of a second and nothing survives it except files in the tree.

**Search by meaning is optional and out of process.** Words alone find most history. Embeddings come from any server with OpenAI's API, by default a local one, so the package carries no machine-learning runtime.

Left out on purpose: agents that talk to each other, a second model provider, automatic merging, fine-tuning, a hosted service. None of them makes a finding more likely to be true.
