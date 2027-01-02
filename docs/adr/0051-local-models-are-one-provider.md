# Local Models Are One Provider

A machine at home can hold language models and draw pictures. Each such program has its own address, its own page and its own idea of a model, and none of them stood where Claude and ChatGPT stand.

**One provider, "Local", for all of it.** Language models come from servers that speak the API of OpenAI, pictures from ComfyUI. The page of Local has both, and says what works now in place of a quota, for there is none.

- A provider for each program was the other choice. Their names say nothing about what can be done, and the list would grow with each experiment.
- A page for pictures alone was the second. fal.ai, LiteLLM and Antigravity draw too, so pictures are asked for in one place, whoever makes them, and all are set up under Providers.

**A session with a local model is Claude Code with another address.** It gets `ANTHROPIC_BASE_URL` and a token that means nothing, in the environment and in `--settings`, and every login that the environment holds is taken out of it. With the address alone, Claude Code sends the login of the subscription to that server; with the token it sends only the token. Both were tried against a server that writes down what it gets, with a made-up login.

- `codex --oss` knows only LM Studio and Ollama.
- `claude --bare` leaves out the hooks that guard a session.
- Anthropic does not support Claude Code with models of others. It can stop working with any version, and then only these sessions do.

**ComfyUI is asked, never changed.** Touchstone reads its queue, history and list of models, and adds its own work. It stops or moves only the one that is meant. Nothing is installed and no setting is touched. What was made is noted apart, since ComfyUI forgets its history when it ends.

**A model needs a workflow.** ComfyUI runs graphs, not models. Some for models that many have come along; others are put into `~/.config/touchstone/workflows/` as ComfyUI exports them for its API. A model without one is shown and says so. To guess a graph makes bad pictures that look like a fault of the model.

**Nothing that costs is made without a yes to that price.** The app asks with the amount, and the order carries the amount that was agreed. The service compares it with the price it knows and refuses where they differ. What was begun before a restart is looked for and not ordered again.

**A key goes in and does not come out.** It is in the keychain of a Mac, elsewhere in a file that only this account can read, and goes only to the address it belongs to. No answer, log or error holds it. One that is refused when it is entered is not kept.

What this does not do: it starts no server and downloads no model. Where nothing answers, the app says what to start.
